/* Path A launcher: calls into the Kotlin/Native static library through the
 * generated poc_api.h function table. Compiled with cosmocc. */
#include <stdio.h>
#include "poc_api.h"

int main(void) {
    poc_ExportedSymbols *k = poc_symbols();
    int rc = k->kotlin.root.kotlinPocRun();
    fprintf(stderr, "launcher: kotlinPocRun returned %d\n", rc);
    return rc;
}
