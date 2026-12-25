/*
 * Copyright (c) 2026 Lino Barreca
 * https://github.com/LinoBarreca/yi-hack-v6
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, version 3.
 *
 * This program is distributed in the hope that it will be useful, but
 * WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
 * General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <http://www.gnu.org/licenses/>.
 */

/*
 * hwsnap - grab one JPEG from a hardware VENC snap channel.
 *
 * The stock Yi media daemon (rmm) configures the full MPP pipeline at boot,
 * including two on-demand JPEG channels (Start=0 in /proc/umap/venc):
 *   chn 2: 1920x1080 JPEG   chn 3: 320x192 JPEG   (fed by the live VPSS group)
 * This tool attaches to that live pipeline from a separate process - no MPP
 * init of our own (yet), rmm keeps ownership - requests a single picture and writes
 * the hardware-encoded JPEG out. Replaces a ~22s software decode/re-encode
 * (imggrabber) with a hardware-encoded JPEG produced in a few milliseconds.
 *
 * The snap channel is SHARED with rmm (cloud/app snapshots use it too): a
 * concurrent request can steal our frame or deliver ours to rmm. Rare and
 * harmless for stills - the caller just retries. Every exit path calls
 * HI_MPI_VENC_StopRecvPic so the channel is always left idle as rmm expects.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <getopt.h>
#include <signal.h>
#include <sys/select.h>
#include <sys/time.h>

#include "hi_comm_venc.h"
#include "mpi_venc.h"
#include "hi_comm_region.h"
#include "mpi_region.h"
#include <time.h>

static long long now_ms(void)
{
    struct timeval te;
    gettimeofday(&te, NULL);
    return te.tv_sec * 1000LL + te.tv_usec / 1000;
}

static void print_usage(char *progname)
{
    fprintf(stderr, "\nUsage: %s [-c CHN] [-o FILE] [-t TIMEOUT_MS] [-d]\n\n", progname);
    fprintf(stderr, "\t-c CHN, --chn CHN\n");
    fprintf(stderr, "\t\tVENC snap channel (default 2 = high res; 3 = low res)\n");
    fprintf(stderr, "\t-o FILE, --output FILE\n");
    fprintf(stderr, "\t\toutput file (default stdout)\n");
    fprintf(stderr, "\t-t TIMEOUT_MS, --timeout TIMEOUT_MS\n");
    fprintf(stderr, "\t\tmax wait for the encoded picture (default 3000)\n");
    fprintf(stderr, "\t-d, --debug\n");
    fprintf(stderr, "\t\tprint timing/debug info to stderr\n");
    fprintf(stderr, "\t-s, --timestamp\n");
    fprintf(stderr, "\t\tburn a timestamp into the frame via an RGN overlay\n");
}

// ---------------------------------------------------------------------------
// Timestamp overlay (RGN): burn "YYYY-MM-DD HH:MM:SS" into the frame via the
// chip's OSD region engine, the same way rmm renders its own timestamp
// (HI_MPI_RGN_Create + SetBitMap + AttachToChn on the VENC channel, before
// StartRecvPicEx). The bitmap is ARGB1555: white glyphs, transparent ground.
// A 5x7 font is all a timestamp needs (digits, colon, hyphen, space).
// ---------------------------------------------------------------------------

// 5x7 glyphs, rows top to bottom, bit 4 = leftmost column.
static const unsigned char font_5x7[][7] = {
    /* 0 */ {0x0e, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0e},
    /* 1 */ {0x04, 0x0c, 0x04, 0x04, 0x04, 0x04, 0x0e},
    /* 2 */ {0x0e, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1f},
    /* 3 */ {0x0e, 0x11, 0x01, 0x06, 0x01, 0x11, 0x0e},
    /* 4 */ {0x02, 0x06, 0x0a, 0x12, 0x1f, 0x02, 0x02},
    /* 5 */ {0x1f, 0x10, 0x1e, 0x01, 0x11, 0x11, 0x0e},
    /* 6 */ {0x06, 0x08, 0x10, 0x1e, 0x11, 0x11, 0x0e},
    /* 7 */ {0x1f, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08},
    /* 8 */ {0x0e, 0x11, 0x11, 0x0e, 0x11, 0x11, 0x0e},
    /* 9 */ {0x0e, 0x11, 0x11, 0x0f, 0x01, 0x02, 0x0c},
    /* : */ {0x00, 0x04, 0x00, 0x00, 0x00, 0x04, 0x00},
    /* - */ {0x00, 0x00, 0x00, 0x1f, 0x00, 0x00, 0x00},
    /* sp */{0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00},
};

static const unsigned char *glyph_for(char c)
{
    if (c >= '0' && c <= '9') return font_5x7[c - '0'];
    if (c == ':') return font_5x7[10];
    if (c == '-') return font_5x7[11];
    return font_5x7[12];
}

#define TS_SCALE 2
#define TS_CELL_W  (5 * TS_SCALE + 2)   /* glyph + 2px gap */
#define TS_CELL_H  (7 * TS_SCALE + 2)

static HI_S32 ts_overlay_attach(VENC_CHN chn, RGN_HANDLE *out_handle,
                                unsigned short **out_bitmap)
{
    char stamp[32];
    time_t now = time(NULL);
    struct tm *lt = localtime(&now);
    if (lt == NULL) return -1;
    snprintf(stamp, sizeof(stamp), "%04d-%02d-%02d %02d:%02d:%02d",
             lt->tm_year + 1900, lt->tm_mon + 1, lt->tm_mday,
             lt->tm_hour, lt->tm_min, lt->tm_sec);

    HI_U32 w = (HI_U32)(strlen(stamp) * TS_CELL_W);
    HI_U32 h = TS_CELL_H;
    unsigned short *bmp = malloc(w * h * 2);
    if (bmp == NULL) return -1;
    memset(bmp, 0, w * h * 2);            /* transparent (alpha = 0) */
    {
        int ci, row, col, dy, dx;
        for (ci = 0; stamp[ci]; ci++) {
            const unsigned char *g = glyph_for(stamp[ci]);
            for (row = 0; row < 7; row++)
                for (col = 0; col < 5; col++) {
                    if (!(g[row] & (0x10 >> col))) continue;
                    for (dy = 0; dy < TS_SCALE; dy++)
                        for (dx = 0; dx < TS_SCALE; dx++)
                            bmp[(ci * TS_CELL_W + col * TS_SCALE + dx) +
                                (row * TS_SCALE + dy) * w] = 0xFFFF;  /* opaque white */
                }
        }
    }

    RGN_ATTR_S attr;
    memset(&attr, 0, sizeof(attr));
    attr.enType = OVERLAY_RGN;
    attr.unAttr.stOverlay.enPixelFmt = PIXEL_FORMAT_RGB_1555;
    attr.unAttr.stOverlay.u32BgColor = 0;
    attr.unAttr.stOverlay.stSize.u32Width = w;
    attr.unAttr.stOverlay.stSize.u32Height = h;

    /* Keep clear of the handles rmm uses for its own snapshot path (chn+3). */
    RGN_HANDLE handle = 20 + chn;
    HI_S32 ret = HI_MPI_RGN_Create(handle, &attr);
    if (ret != HI_SUCCESS) {
        free(bmp);
        return ret;
    }

    BITMAP_S bitmap;
    memset(&bitmap, 0, sizeof(bitmap));
    bitmap.enPixelFormat = PIXEL_FORMAT_RGB_1555;
    bitmap.u32Width = w;
    bitmap.u32Height = h;
    bitmap.pData = bmp;
    ret = HI_MPI_RGN_SetBitMap(handle, &bitmap);
    if (ret != HI_SUCCESS) {
        HI_MPI_RGN_Destroy(handle);
        free(bmp);
        return ret;
    }

    MPP_CHN_S mchn;
    memset(&mchn, 0, sizeof(mchn));
    mchn.enModId = HI_ID_VENC;
    mchn.s32DevId = 0;
    mchn.s32ChnId = chn;

    /* Bottom-left, clear of the subject's face in most shots. Fall back to
     * the top-left corner if the channel geometry can't be read. */
    HI_U32 y = 16;
    {
        VENC_CHN_ATTR_S chn_attr_v;
        if (HI_MPI_VENC_GetChnAttr(chn, &chn_attr_v) == HI_SUCCESS &&
            chn_attr_v.stVeAttr.stAttrMjpeg.u32PicHeight > h + 24)
            y = chn_attr_v.stVeAttr.stAttrMjpeg.u32PicHeight - h - 8;
    }

    RGN_CHN_ATTR_S chn_attr;
    memset(&chn_attr, 0, sizeof(chn_attr));
    chn_attr.bShow = HI_TRUE;
    chn_attr.enType = OVERLAY_RGN;
    chn_attr.unChnAttr.stOverlayChn.stPoint.s32X = 16;
    chn_attr.unChnAttr.stOverlayChn.stPoint.s32Y = (HI_S32)y;
    chn_attr.unChnAttr.stOverlayChn.u32FgAlpha = 128;
    chn_attr.unChnAttr.stOverlayChn.u32BgAlpha = 0;
    chn_attr.unChnAttr.stOverlayChn.u32Layer = 0;

    ret = HI_MPI_RGN_AttachToChn(handle, &mchn, &chn_attr);
    if (ret != HI_SUCCESS) {
        HI_MPI_RGN_Destroy(handle);
        free(bmp);
        return ret;
    }

    *out_handle = handle;
    *out_bitmap = bmp;
    return HI_SUCCESS;
}

static void ts_overlay_detach(RGN_HANDLE handle, unsigned short *bitmap, VENC_CHN chn)
{
    MPP_CHN_S mchn;
    memset(&mchn, 0, sizeof(mchn));
    mchn.enModId = HI_ID_VENC;
    mchn.s32DevId = 0;
    mchn.s32ChnId = chn;
    HI_MPI_RGN_DetachFromChn(handle, &mchn);
    HI_MPI_RGN_Destroy(handle);
    free(bitmap);
}

int main(int argc, char **argv)
{
    VENC_CHN chn = 2;
    const char *out_file = NULL;
    int timeout_ms = 3000;
    int debug = 0;
    int timestamp = 0;
    RGN_HANDLE ts_handle = 0;
    unsigned short *ts_bitmap = NULL;

    VENC_RECV_PIC_PARAM_S recv_param;
    VENC_CHN_STAT_S stat;
    VENC_STREAM_S stream;
    struct timeval tv;
    fd_set read_fds;
    FILE *fout = stdout;
    HI_S32 fd, ret;
    HI_U32 i;
    long long t0, t1;
    int exit_code = 1;
    int started = 0;
    unsigned char *jpeg_buf = NULL;
    HI_U32 jpeg_len = 0, packs = 0;

    // A cancelled request in the live viewer closes our stdout pipe; without this a
    // write below would raise SIGPIPE and kill us before ReleaseStream, leaking the
    // VENC buffer (see the release-before-write note further down). Ignore it so the
    // write just fails and we still clean up.
    signal(SIGPIPE, SIG_IGN);

    while (1) {
        static struct option long_options[] = {
            {"chn",     required_argument, 0, 'c'},
            {"output",  required_argument, 0, 'o'},
            {"timeout", required_argument, 0, 't'},
            {"debug",   no_argument,       0, 'd'},
            {"timestamp", no_argument,     0, 's'},
            {"help",    no_argument,       0, 'h'},
            {0, 0, 0, 0}
        };
        int c = getopt_long(argc, argv, "c:o:t:dhs", long_options, NULL);
        if (c == -1) break;

        switch (c) {
        case 'c': chn = atoi(optarg); break;
        case 'o': out_file = optarg; break;
        case 't': timeout_ms = atoi(optarg); break;
        case 'd': debug = 1; break;
        case 's': timestamp = 1; break;
        case 'h':
        default:
            print_usage(argv[0]);
            return 1;
        }
    }

    // Same disable switch imggrabber honors: keeps both capture backends
    // consistent regardless of which one a caller invokes directly.
    if (access("/tmp/snapshot.disabled", F_OK) == 0) {
        fprintf(stderr, "Snapshot is disabled\n");
        return 0;
    }

    t0 = now_ms();

    // Burn the timestamp into the frame before grabbing. A failure here is
    // non-fatal: a plain frame is better than no frame.
    if (timestamp) {
        HI_S32 ret = ts_overlay_attach(chn, &ts_handle, &ts_bitmap);
        if (ret != HI_SUCCESS && debug)
            fprintf(stderr, "timestamp overlay attach failed: %#x (continuing without)\n", ret);
    }

    // Ask the live pipeline for exactly one picture on the snap channel.
    memset(&recv_param, 0, sizeof(recv_param));
    recv_param.s32RecvPicNum = 1;
    ret = HI_MPI_VENC_StartRecvPicEx(chn, &recv_param);
    if (ret != HI_SUCCESS) {
        fprintf(stderr, "HI_MPI_VENC_StartRecvPicEx(%d) failed: %#x\n", chn, ret);
        goto out_stop;
    }
    started = 1;

    fd = HI_MPI_VENC_GetFd(chn);
    if (fd < 0) {
        fprintf(stderr, "HI_MPI_VENC_GetFd(%d) failed: %#x\n", chn, fd);
        goto out_stop;
    }

    FD_ZERO(&read_fds);
    FD_SET(fd, &read_fds);
    tv.tv_sec = timeout_ms / 1000;
    tv.tv_usec = (timeout_ms % 1000) * 1000;
    ret = select(fd + 1, &read_fds, NULL, NULL, &tv);
    if (ret < 0) {
        fprintf(stderr, "select failed\n");
        goto out_stop;
    }
    if (ret == 0) {
        fprintf(stderr, "timed out after %d ms (concurrent snapshot? retry)\n", timeout_ms);
        goto out_stop;
    }

    ret = HI_MPI_VENC_Query(chn, &stat);
    if (ret != HI_SUCCESS) {
        fprintf(stderr, "HI_MPI_VENC_Query(%d) failed: %#x\n", chn, ret);
        goto out_stop;
    }
    if (stat.u32CurPacks == 0) {
        fprintf(stderr, "no packs available (frame stolen by a concurrent snapshot? retry)\n");
        goto out_stop;
    }

    memset(&stream, 0, sizeof(stream));
    stream.pstPack = malloc(sizeof(VENC_PACK_S) * stat.u32CurPacks);
    if (stream.pstPack == NULL) {
        fprintf(stderr, "malloc failed\n");
        goto out_stop;
    }
    stream.u32PackCount = stat.u32CurPacks;
    ret = HI_MPI_VENC_GetStream(chn, &stream, timeout_ms);
    if (ret != HI_SUCCESS) {
        fprintf(stderr, "HI_MPI_VENC_GetStream(%d) failed: %#x\n", chn, ret);
        free(stream.pstPack);
        goto out_stop;
    }

    // Copy the encoded bytes into our own buffer and RELEASE the VENC stream BEFORE
    // writing anything to the output. Writing to stdout can block or hit a broken
    // pipe (a cancelled HTTP request in the live viewer), and if that killed us
    // between GetStream and ReleaseStream the VENC buffer would leak.
    packs = stream.u32PackCount;
    jpeg_len = 0;
    for (i = 0; i < stream.u32PackCount; i++)
        jpeg_len += stream.pstPack[i].u32Len - stream.pstPack[i].u32Offset;
    jpeg_buf = malloc(jpeg_len);
    if (jpeg_buf != NULL) {
        HI_U32 off = 0;
        for (i = 0; i < stream.u32PackCount; i++) {
            VENC_PACK_S *pack = &stream.pstPack[i];
            HI_U32 len = pack->u32Len - pack->u32Offset;
            memcpy(jpeg_buf + off, pack->pu8Addr + pack->u32Offset, len);
            off += len;
        }
    }

    ret = HI_MPI_VENC_ReleaseStream(chn, &stream);
    if (ret != HI_SUCCESS)
        fprintf(stderr, "HI_MPI_VENC_ReleaseStream(%d) failed: %#x\n", chn, ret);
    free(stream.pstPack);

    // Frame is already captured; take the overlay back before writing output.
    if (ts_bitmap) {
        ts_overlay_detach(ts_handle, ts_bitmap, chn);
        ts_bitmap = NULL;
    }

    if (jpeg_buf == NULL) {
        fprintf(stderr, "malloc failed\n");
        goto out_stop;
    }

    // From here the VENC buffer is already back with the encoder, so a SIGPIPE or a
    // short write below can no longer leak it or wedge the channel.
    if (out_file != NULL) {
        fout = fopen(out_file, "w");
        if (fout == NULL) {
            fprintf(stderr, "cannot open %s\n", out_file);
            free(jpeg_buf);
            goto out_stop;
        }
    }

    fwrite(jpeg_buf, 1, jpeg_len, fout);
    fflush(fout);
    if (out_file != NULL)
        fclose(fout);
    free(jpeg_buf);

    t1 = now_ms();
    if (debug)
        fprintf(stderr, "JPEG captured from chn %d in %lld ms (%u packs)\n",
                chn, t1 - t0, packs);
    exit_code = 0;

out_stop:
    if (ts_bitmap)
        ts_overlay_detach(ts_handle, ts_bitmap, chn);
    if (started) {
        ret = HI_MPI_VENC_StopRecvPic(chn);
        if (ret != HI_SUCCESS)
            fprintf(stderr, "HI_MPI_VENC_StopRecvPic(%d) failed: %#x\n", chn, ret);
    }
    return exit_code;
}
