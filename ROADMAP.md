# K1OS roadmap

Stage: 1.0.0-alpha.1

Stages go in order: `[x]` is done, `[ ]` is planned. The current stage is the first unfinished one.

## Generation 0: the Linux profile
- [x] ISO on Linux 7.0 with busybox, runit and fish, booted by GRUB
- [x] `system.squashfs` with overlayfs: a persistent partition or RAM mode
- [x] The WARP package manager in the base system
- [x] Container image `ghcr.io/keytron/k1os`
- [x] Disk installer `k1os-install`
- [x] Node.js and Tailscale packages

## Generation 1: booting on our own K1K kernel
- [x] ISO on K1K, BIOS and UEFI boot
- [x] FAT16 disk with services in `/SVC`
- [x] Boot test in CI on the self-hosted K1 lab runners (4 CPUs, NVMe)
- [x] First release, 1.0.0-alpha.1

## Converging the profiles
- [x] File protocol in K1K so services read files themselves
- [x] K1OS services delivered to `/SVC` as WARP packages (platform `k1k-x86_64`, WARP 0.4.12; the disk is staged by `warp --root … --platform k1k-x86_64 install`)
- [x] A terminal and shell on K1K (the `sh` service, `make test-shell` in K1K)
- [x] Networking on K1K (`virtio-net-pci` wired in `scripts/build-k1k.sh`, `Makefile`, and releases; DHCP + gateway ping verified in `make test`)
- [x] Native crash-safe K1FS volume on K1K (`make k1fs-disk` → `k1os-k1k-k1fs.img` on NVMe 1, ring-3 `k1fs` service, UTF-8/`LIST2`/cross-dir rename/`rmdir` + persistence verified in `make test`)
- [x] CMOS RTC wall clock + RDRAND/GETRANDOM entropy on K1K (kernel latches the RTC at boot, syscalls 30/31, libc `time()`; `chello: rtc/rng: ok` verified in `make test` under both KVM and TCG)
- [x] Server shell v9 on K1K (dual-volume VFS `/` + `/k1fs`, `SYS_TASK_LIST` `ps`/`free`, `SYS_DMESG` `dmesg [n]` kernel ring buffer, `SYS_WAIT`/`SYS_KILL` + oneshot `run <path> [args...]`/`runbg`/`kill`, command lists `;`/`&&`/`||` + `$?`, `#` comments, `source <script>`, `test`/`[ ]`, `diff`, `basename`/`dirname`, pipelines `|`, `>`/`>>` output redirection, `find`, `cut`, `tr`, `sha256`, `which`, `true`/`false`, `grep -i/-v/-c`, `tail`, `sort -r`, `uniq -c`, `tee`, `seq`, `sleep`, `hostname`, `echo $VAR`, `df` (`STATFS`), `ifconfig` (`netproto::INFO`), `ss` (`netproto::SOCKS`), `env`/`export`, `hexdump`, `warp` status, `resolve` via `?net`, `head`, `wc`, `date` and file ops)
- [x] Network stack `net` v3: multi-socket TCP `LISTEN`/`ACCEPT`, UDP IPC sockets, IPv4 routing table (LPM), fragment reassembly, virtio-net MSI-X interrupts, `netproto::INFO`/`SOCKS` + `fsproto::STATFS` + `SYS_DMESG` server telemetry, and ring-3 server `k1srv` (HTTP `:8080` `/status`, `/k1fs`, `/metrics` JSON, `/dmesg` + UDP `:8081` verified end-to-end in `make test` via `hostfwd`)
- [x] Native K1FS WARP store & atomic package activation/rollback (`/warp/{store,staging,active,prev}` on `nvme1`, dual-volume `/k1fs` VFS in `libc`, opt-in K1FS-CRYPT slices 1–2 `Argon2id` + `ChaCha20-Poly1305` AEAD engine + ring-3 `k1fs` `Plain`/`Locked`/`Unlocked` mount/unlock/lock with volatile wipe, verified in `make test` + `make test-k1fs-crypt` + `mkfs-k1fs verify`)
- [x] `/SVC` integrity & update guard at boot (`warp-init` step 1 offline Ed25519 + BearSSL SHA-256 of `/SVC/*.ELF`, step 2 online signed index + rollback protection + next-boot staging + trial-boot rollback guard with graceful offline fallback, verified in `make test`)
- [x] POSIX `libc` foundation v5 (`open`/`read`/`write`/`lseek`/`close`/`stat`/`fstat`, `opendir`/`readdir`/`closedir`, `getcwd`/`chdir`/`access`/`isatty`/`sleep`/`usleep`/`nanosleep`, `poll`, `strtok_r`/`strcasecmp`/`strncasecmp`/`strndup`, heapsort `qsort`/`bsearch`, `getopt`, `gmtime_r`/`localtime_r`/`strftime`, `dirname`/`basename`, `strtol`/`strtoul`/`strtoll`/`strtoull`, `realpath`, `fseek`/`rewind`/`ferror`/`clearerr`/`ungetc`, `sscanf`/`vsscanf`, `fnmatch`, `argv`/`envp`, `getpid`, `posix_spawn`/`waitpid`/`kill`, `getenv`/`setenv`, `clock_gettime`/`gettimeofday`, POSIX `socket()` API over `netproto`, page-backed `mmap`/`munmap` & large `malloc`) + HTTP/1.1 `chunked` & BearSSL X.509 CA validation in `libc/curl` (verified in `make test`)
- [x] Arbitrary ring-3 preemption (`ret_from_user`) in K1K, proven by a zero-syscall CPU-hog autotest in `make test`
- [x] Native WARP client running on K1K itself (`user/c/warp` in `/SVC/WARP.ELF`: signed `.warp` download, Ed25519 + SHA-256 verification, RFC 1951/1952 gzip/ustar extraction, atomic install/upgrade/rollback on K1FS)
- [x] Kernel integration docs (`docs/MIGRATION.md`, `docs/MIGRATION.ru.md`) updated for K1K

## Other architectures
K1OS builds only for x86_64 today.
- [ ] An aarch64 image, both on K1K and in the Linux profile
- [ ] WARP packages for aarch64
- [ ] Apple Silicon
- [ ] RISC-V (riscv64) — once there is real hardware to test on

## Later
- [ ] The K1DE graphical environment (postponed until the MVP)
