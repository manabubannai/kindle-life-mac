/* Kindle(MTP)から1ファイルを取り出す。
 *
 * なぜ自前かというと、libmtp付属のCLI（mtp-files → mtp-getfile）だと
 * コマンドごとにMTPセッションが切れ、Kindleがその都度USBから消えてしまうため。
 * 「一覧して目的のファイルを見つける」「ダウンロードする」を1セッションでやる必要がある。
 * オブジェクトIDは接続のたびに変わるので、ファイル名で探すこと。
 *
 * ビルド: clang -O2 -o kindle-pull kindle_pull.c $(pkg-config --cflags --libs libmtp)
 * 使い方: kindle-pull "My Clippings.txt" /path/to/out.txt
 * 終了コード: 0=成功 / 2=端末が見つからない / 3=ファイルが見つからない / 4=転送失敗
 */
#include <libmtp.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

int main(int argc, char **argv) {
    const char *target = (argc > 1) ? argv[1] : "My Clippings.txt";
    const char *outpath = (argc > 2) ? argv[2] : "My Clippings.txt";

    LIBMTP_Init();
    LIBMTP_mtpdevice_t *dev = LIBMTP_Get_First_Device();
    if (dev == NULL) {
        fprintf(stderr, "kindle-pull: MTP端末が見つかりません\n");
        return 2;
    }

    char *name = LIBMTP_Get_Friendlyname(dev);
    fprintf(stderr, "kindle-pull: 接続 %s\n", name ? name : "(no name)");

    LIBMTP_file_t *files = LIBMTP_Get_Filelisting_With_Callback(dev, NULL, NULL);
    uint32_t id = 0;
    uint64_t size = 0;
    for (LIBMTP_file_t *f = files; f != NULL; f = f->next) {
        if (f->filename != NULL && strcasecmp(f->filename, target) == 0) {
            id = f->item_id;
            size = f->filesize;
            break;
        }
    }

    int rc = 0;
    if (id == 0) {
        fprintf(stderr, "kindle-pull: '%s' が見つかりません\n", target);
        rc = 3;
    } else {
        fprintf(stderr, "kindle-pull: %s (id=%u, %llu bytes) を取得\n",
                target, id, (unsigned long long)size);
        if (LIBMTP_Get_File_To_File(dev, id, outpath, NULL, NULL) != 0) {
            LIBMTP_Dump_Errorstack(dev);
            LIBMTP_Clear_Errorstack(dev);
            rc = 4;
        }
    }

    for (LIBMTP_file_t *f = files; f != NULL;) {
        LIBMTP_file_t *next = f->next;
        LIBMTP_destroy_file_t(f);
        f = next;
    }
    LIBMTP_Release_Device(dev);
    return rc;
}
