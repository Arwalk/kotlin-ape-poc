# Running the Kotlin APE on your Mac

`kotlin-poc.com` is an **Actually Portable Executable** built from Kotlin source
(`src/kotlin/main.kt`). The same file runs on Linux, macOS, and Windows
(verified); the BSDs are engineered for but untested. It is a **fat binary**
(x86_64 + aarch64), so on Apple Silicon it runs **natively — no Rosetta needed**.

## Steps

```sh
cd <this repo>/dist
chmod +x kotlin-poc.com
./kotlin-poc.com
```

If Gatekeeper complains (it usually won't for a locally created file):
`xattr -d com.apple.quarantine kotlin-poc.com`

If your shell refuses to execute it directly, run `sh ./kotlin-poc.com`
(the APE header is a real shell script that bootstraps the embedded loader).

## Expected output on Apple Silicon

```
CHECK: kotlin-native 2.3.21 on LINUX/ARM64
CHECK: args=[]
CHECK: features point=Point(x=3, y=4) doubled=2+4+6 lambda=42 s=NILTOK
CHECK: exceptions caught=boom finally=yes npe-caught deep=deep
CHECK: gc garbageChecksum=20004900 survivors=50 badSurvivors=0 chain=50
CHECK: done
```

(`on LINUX/...` is expected even on macOS — Kotlin's `Platform.osFamily` is a
compile-time constant of the linux_x64/linux_arm64 compiler targets. The
syscalls underneath are translated to the real host OS by cosmopolitan at
runtime. On an Intel Mac or under Rosetta you'd see `LINUX/X64` instead.)

Also try: `./kotlin-poc.com exit42; echo $?` → should print `42`.

## Other systems

- **Windows**: copy `kotlin-poc.exe` (same bytes) to a Windows machine and run it.
  Verified on real hardware. Note: exit codes surface in cosmo's wait-status
  convention (`status << 8`), so `exit42` reads as 10752 in `%ERRORLEVEL%`.
- **Linux**: `./kotlin-poc.com` on x86_64 or arm64; `kotlin-poc-linux-x86_64.elf` is a plain-ELF variant.

Verify integrity with `shasum -a 256 -c SHA256SUMS`.
