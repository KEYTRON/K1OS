# Kernel Integration Guide (K1K & Legacy Linux)

Language: English (default) | [Русская версия](MIGRATION.ru.md)

> This file is still named `MIGRATION.md` for backward compatibility.
> Generation 1 of K1OS boots on our own **[K1K](https://github.com/KEYTRON/K1K)**
> kernel by default (`KERNEL=k1k`); the Generation 0 Linux 7.0 stack remains
> available as the legacy profile (`KERNEL=linux`) and powers the container image.

## K1OS Positioning

K1OS is migrating step by step from a Linux-based Generation 0 system to a
native Generation 1 operating system built on our own hybrid, capability-based
microkernel **K1K** (Rust `no_std`, x86_64, Limine BIOS + UEFI) and our own
package manager **[WARP](https://github.com/KEYTRON/WARP)**.

- **K1K** owns scheduling, address spaces, IPC endpoints, notifications, and
  capabilities.
- **Everything else runs in ring 3** as isolated, supervisor-restarted services:
  NVMe storage (`blk`, `blk1`), PS/2 keyboard (`kbd`), virtio-net + TCP/IP/DHCP/DNS
  (`net`), FAT16 boot/compatibility volume (`fs`), native crash-safe K1FS volume
  (`k1fs`), shell (`sh` v2, dual-volume `/` + `/k1fs`), HTTP status server
  (`k1srv` on :8080), and C programs built against K1K's freestanding libc +
  BearSSL + curl subset. The kernel also latches the CMOS RTC wall clock and
  RDRAND/GETRANDOM entropy at boot (syscalls 30/31, libc `time()`).

## Responsibilities: K1K vs K1OS vs WARP

| Repository | Responsibility |
|------------|----------------|
| **K1K** (`KEYTRON/K1K`) | Privileged core, syscall ABI, ring-3 runtime (`k1k-rt`), embedded drivers (`kbd`, `blk`, `net`, `k1fs`, `fs`), freestanding C library (`libc/`, BearSSL, `libk1kcurl`), K1FS format & host tests |
| **K1OS** (`KEYTRON/K1OS`) | Boot media assembly (`scripts/build-k1k.sh`), Limine branding & ISO, NVMe disk staging (FAT16 `/SVC` + K1FS data volume), end-to-end QEMU boot tests, CI & releases, plus the legacy Linux profile (`KERNEL=linux`) |
| **WARP** (`KEYTRON/WARP`) | Signed package format & index, staging `/SVC` and `MANIFEST.TXT` for `k1k-x86_64` (`warp --root … --platform k1k-x86_64 install`), and target native package manager on K1K |

If `K1OS`, `K1K`, and `WARP` are checked out side by side, `scripts/build-k1k.sh`
uses `../K1K` and `../WARP` automatically (override via `K1K_SOURCE_DIR` and
`WARP_SOURCE_DIR`).

## K1K Boot & Media Architecture (`KERNEL=k1k`, default)

### 1. Boot Pipeline
1. **Limine** (BIOS or UEFI) loads `/boot/k1k` from `build/k1k/k1os-k1k.iso`.
2. **K1K** brings up PMM/VMM/growing heap, ACPI/APIC/HPET/TSC, SMP, and starts
   the embedded ring-3 services:
   - `kbd` (PS/2 keyboard via IRQ notification + port capability)
   - `blk` (first NVMe controller — FAT16 `/SVC` volume)
   - `blk1` + `k1fs` (optional second NVMe controller — native crash-safe K1FS
     volume; `k1fs` holds **only** the `blk1` capability and its own request
     endpoint)
   - `net` (modern `virtio-net-pci` — ARP, IPv4, ICMP, DHCP, UDP/DNS, TCP)
   - `fs` (mounts FAT16 via `blk`, probes `blkproto::FLUSH`, reads
     `/SVC/MANIFEST.TXT`, and spawns listed services with only their declared
     capabilities)
3. **Supervisor** monitors every service and restarts crashed ring-3 tasks
   without rebooting the machine.

### 2. Storage Split: FAT16 Compatibility + K1FS Native
- **NVMe 0 (`k1os-k1k-disk.img`, FAT16)**: boot/exchange volume holding `/SVC/*.ELF`
  and `/SVC/MANIFEST.TXT`, staged by WARP for platform `k1k-x86_64`.
- **NVMe 1 (`k1os-k1k-k1fs.img`, K1FS v1)**: native crash-safe copy-on-write
  volume (A/B superblocks, CRC32 metadata, 4 KiB blocks, extents, UTF-8 long
  names, atomic cross-directory rename, NVMe `FLUSH` commit barrier). Designed
  as the future WARP store and atomic package activation volume.

### 3. Build & Test Commands (`KERNEL=k1k`)

```bash
# Build K1K release kernel + ring-3 services into build/k1k/
make kernel

# Build Limine ISO with K1OS branding
make iso

# Build FAT16 /SVC service disk (staged by WARP) and K1FS data disk
make disk
make k1fs-disk

# Headless QEMU boot test (4 CPUs, NVMe FAT16 + K1FS, virtio-net)
# Verifies RTC/RDRAND, k1srv HTTP :8080 via hostfwd (host fetches /status + /k1fs)
make test

# Interactive QEMU session (KVM, serial on stdio)
# k1srv is forwarded to http://127.0.0.1:18080/status and /k1fs (K1SRV_PORT to override)
make qemu
```

## Legacy Linux Profile (`KERNEL=linux`)

The Generation 0 Linux 7.0 profile (`initramfs -> system.squashfs + overlayfs ->
switch_root -> runit + fish + warp`) is preserved for container images
(`ghcr.io/keytron/k1os`) and host tooling while K1K's native userspace matures.

```bash
make KERNEL=linux kernel rootfs iso
make KERNEL=linux qemu
make image
```

## Integration Rules

- Keep K1K sources out-of-tree: `scripts/build-k1k.sh` syncs `../K1K` into
  `build/k1k/src` and records `K1K_VERSION`, `K1K_COMMIT`, `WARP_VERSION`, and
  `WARP_COMMIT` in both the FAT `/README.TXT` and CI release artifacts.
- Never silently mix stale `build/k1k/k1k.elf` with a newer K1K checkout:
  `ensure_kernel` checks `K1K_COMMIT` before producing ISO/disk media.
- Every new K1K subsystem integrated into K1OS (storage, networking, K1FS,
  WARP) must be verified by `make test` in `scripts/build-k1k.sh`.

## License

Apache License 2.0 — see `LICENSE`.
