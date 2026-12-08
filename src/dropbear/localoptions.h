#ifndef DROPBEAR_LOCALOPTIONS_H
#define DROPBEAR_LOCALOPTIONS_H

#define DSS_PRIV_FILENAME "/tmp/sd/yi-hack-v5/etc/dropbear/dropbear_dss_host_key"
#define RSA_PRIV_FILENAME "/tmp/sd/yi-hack-v5/etc/dropbear/dropbear_rsa_host_key"
#define ECDSA_PRIV_FILENAME "/tmp/sd/yi-hack-v5/etc/dropbear/dropbear_ecdsa_host_key"
#define ED25519_PRIV_FILENAME "/tmp/sd/yi-hack-v5/etc/dropbear/dropbear_ed25519_host_key"

#define DROPBEAR_PATH_SSH_PROGRAM "/tmp/sd/yi-hack-v5/bin/dbclient"

#define DEFAULT_PATH "/usr/bin:/usr/sbin:/bin:/sbin:/tmp/sd/yi-hack-v5/bin:/tmp/sd/yi-hack-v5/sbin:/tmp/sd/yi-hack-v5/usr/bin:/tmp/sd/yi-hack-v5/usr/sbin"
/* root sessions use DEFAULT_ROOT_PATH instead of DEFAULT_PATH */
#define DEFAULT_ROOT_PATH DEFAULT_PATH

#endif /* DROPBEAR_LOCALOPTIONS_H */
