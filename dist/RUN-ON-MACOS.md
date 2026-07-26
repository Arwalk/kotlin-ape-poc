# Running the Kotlin APE on your Mac

`kotlin-poc.com` is an **Actually Portable Executable** built from Kotlin source
(`src/kotlin/main.kt`). The same file runs on Linux, macOS, Windows, and BSDs.
This build contains x86_64 code only, so on Apple Silicon it runs under Rosetta 2.

## Steps

```sh
cd <this repo>/dist

# One-time, Apple Silicon only, if Rosetta 2 isn't installed yet:
softwareupdate --install-rosetta --agree-to-license

chmod +x kotlin-poc.com
./kotlin-poc.com
```

If Gatekeeper complains (it usually won't for a locally created file):
`xattr -d com.apple.quarantine kotlin-poc.com`

If your shell refuses to execute it, run it via sh: `sh ./kotlin-poc.com`
(the APE header is a real shell script that bootstraps the embedded loader).

## Expected output

```
CHECK: kotlin-native 2.3.21 on LINUX/X64
CHECK: args=[]
CHECK: features point=Point(x=3, y=4) doubled=2+4+6 lambda=42 s=NILTOK
CHECK: exceptions caught=boom finally=yes npe-caught deep=deep
CHECK: gc garbageChecksum=20004900 survivors=50 badSurvivors=0 chain=50
CHECK: done
```

(`on LINUX/X64` is expected even on macOS — Kotlin's `Platform.osFamily` is a
compile-time constant baked in by the linux_x64 compiler target. The syscalls
underneath are translated to the real host OS by cosmopolitan at runtime.)

Also try: `./kotlin-poc.com exit42; echo $?` → should print `42`.

## Other systems

- **Windows**: copy `kotlin-poc.exe` (same bytes) to a Windows machine and run it. Untested — see README limitations.
- **Linux (x86_64)**: `./kotlin-poc.com` directly, or the plain-ELF variant `kotlin-poc-linux-x86_64.elf`.

Verify integrity with `shasum -a 256 -c SHA256SUMS`.
