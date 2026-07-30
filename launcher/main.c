/* Path A launcher: calls into the Kotlin/Native static library through the
 * generated poc_api.h function table. Compiled with cosmocc.
 *
 * Kept as the artifact of the DISPROVEN control experiment (WRITEUP §3/§6):
 * konan's prebuilt objects link and start threads but deadlock at wall #4.
 * poc_api.h is not committed — it is generated next to libpoc.a by
 * `konanc -produce static` (scripts/10-build-kotlin.sh) into patha/. */
#include <stdio.h>
#include "poc_api.h"

int main(void) {
    poc_ExportedSymbols *k = poc_symbols();
    int rc = k->kotlin.root.kotlinPocRun();
    fprintf(stderr, "launcher: kotlinPocRun returned %d\n", rc);
    return rc;
}
