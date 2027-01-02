#!/bin/bash
# Build K1OS boot media on the K1K kernel.
#
# The kernel lives in its own repository (KEYTRON/K1K). We take it from
# K1K_SOURCE_DIR (default: sibling ../K1K checkout, or clone K1K_REPO_URL),
# copy the sources out of tree so a read-only checkout works, build the
# release kernel + services with K1K's own Makefile, and produce:
#
#   build/k1k/k1os-k1k.iso        Limine ISO (BIOS + UEFI) with K1OS branding
#   build/k1k/k1os-k1k-disk.img   FAT16 image with /SVC services (NVMe 0)
#   build/k1k/k1os-k1k-k1fs.img   K1FS native crash-safe data volume (NVMe 1)
#   build/k1k/k1k.elf             the kernel
#
# Usage: build-k1k.sh [kernel|iso|disk|k1fs-disk|test|all]

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/build/k1k"
SRC_DIR="${OUT_DIR}/src"
K1K_SOURCE_DIR="${K1K_SOURCE_DIR:-}"
K1K_REPO_URL="${K1K_REPO_URL:-https://github.com/KEYTRON/K1K.git}"
K1K_REPO_REF="${K1K_REPO_REF:-main}"
QEMUFLAGS="${QEMUFLAGS:--m 512M -smp 4}"
K1SRV_PORT="${K1SRV_PORT:-18080}"
K1SRV_UDP_PORT="${K1SRV_UDP_PORT:-18081}"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
log()  { echo -e "${GREEN}[k1k]${NC} $1"; }
warn() { echo -e "${YELLOW}[k1k]${NC} $1"; }
die()  { echo -e "${RED}[k1k]${NC} $1"; exit 1; }

find_source() {
    if [ -n "${K1K_SOURCE_DIR}" ] && [ -f "${K1K_SOURCE_DIR}/kernel/Cargo.toml" ]; then
        echo "$(cd "${K1K_SOURCE_DIR}" && pwd)"
        return
    fi
    if [ -f "${ROOT_DIR}/../K1K/kernel/Cargo.toml" ]; then
        echo "$(cd "${ROOT_DIR}/../K1K" && pwd)"
        return
    fi
    if [ ! -d "${OUT_DIR}/clone/.git" ]; then
        log "Cloning ${K1K_REPO_URL} (${K1K_REPO_REF})" >&2
        git clone --depth=1 --branch "${K1K_REPO_REF}" "${K1K_REPO_URL}" "${OUT_DIR}/clone" >&2 \
            || die "K1K source not found: set K1K_SOURCE_DIR or keep a ../K1K checkout"
    fi
    echo "${OUT_DIR}/clone"
}

sync_source() {
    local src; src="$(find_source)"
    mkdir -p "${SRC_DIR}"
    log "Syncing K1K sources from ${src}"
    rsync -a --no-owner --no-group --delete \
        --exclude '/kernel/target' --exclude '/user/target' --exclude '/build' \
        --exclude '/.git' \
        "${src}/" "${SRC_DIR}/"
    (cd "${src}" && git rev-parse --short HEAD 2>/dev/null || echo unknown) > "${OUT_DIR}/K1K_COMMIT"
    grep -m1 '^version' "${SRC_DIR}/kernel/Cargo.toml" | sed 's/.*"\(.*\)"/\1/' > "${OUT_DIR}/K1K_VERSION"
    log "K1K $(cat "${OUT_DIR}/K1K_VERSION") @ $(cat "${OUT_DIR}/K1K_COMMIT")"
}

# K1K stages the /SVC of its disk with WARP (platform k1k-x86_64): take the sibling WARP checkout,
# the same one packages/warp/build.sh uses, or clone it.
find_warp() {
    if [ -n "${WARP_SOURCE_DIR:-}" ] && [ -f "${WARP_SOURCE_DIR}/tools/make-index.py" ]; then
        echo "$(cd "${WARP_SOURCE_DIR}" && pwd)"; return
    fi
    if [ -f "${ROOT_DIR}/../WARP/tools/make-index.py" ]; then
        echo "$(cd "${ROOT_DIR}/../WARP" && pwd)"; return
    fi
    if [ ! -d "${OUT_DIR}/warp-clone/.git" ]; then
        log "Cloning WARP" >&2
        git clone --depth=1 https://github.com/KEYTRON/WARP.git "${OUT_DIR}/warp-clone" >&2 \
            || die "WARP source not found: set WARP_SOURCE_DIR or keep a ../WARP checkout"
    fi
    echo "${OUT_DIR}/warp-clone"
}

k1k_make() {
    WARP_SRC="${WARP_SRC:-$(find_warp)}" make -C "${SRC_DIR}" PROFILE=release "$@"
}

build_kernel() {
    sync_source
    log "Building kernel and services (release)"
    k1k_make kernel
    cp "${SRC_DIR}/kernel/target/x86_64-unknown-none/release/k1k" "${OUT_DIR}/k1k.elf"
}

# A stale `build/k1k` must never be mixed with a freshly selected K1K source:
# the ISO, disk manifest and provenance must describe the same kernel revision.
ensure_kernel() {
    local previous=""
    [ -f "${OUT_DIR}/K1K_COMMIT" ] && previous="$(cat "${OUT_DIR}/K1K_COMMIT")"
    sync_source
    if [ ! -f "${OUT_DIR}/k1k.elf" ] || [ "${previous}" != "$(cat "${OUT_DIR}/K1K_COMMIT")" ]; then
        log "K1K source changed (or no kernel artifact); rebuilding kernel"
        k1k_make kernel
        cp "${SRC_DIR}/kernel/target/x86_64-unknown-none/release/k1k" "${OUT_DIR}/k1k.elf"
    fi
}

build_iso() {
    ensure_kernel
    log "Building Limine ISO"
    k1k_make limine
    cat > "${OUT_DIR}/limine.conf" <<EOF
timeout: 3
serial: yes
verbose: no
interface_branding: K1OS $(cat "${ROOT_DIR}/VERSION" 2>/dev/null || echo dev) / K1K $(cat "${OUT_DIR}/K1K_VERSION")

/K1OS (K1K kernel)
    protocol: limine
    path: boot():/boot/k1k
    kaslr: no

/K1OS (K1K kernel, autotest)
    protocol: limine
    path: boot():/boot/k1k
    kaslr: no
    cmdline: autotest
EOF
    (cd "${SRC_DIR}" && sh tools/mkiso.sh "${OUT_DIR}/k1k.elf" "${OUT_DIR}/limine.conf" "${OUT_DIR}/k1os-k1k.iso")
    log "ISO: ${OUT_DIR}/k1os-k1k.iso ($(du -sh "${OUT_DIR}/k1os-k1k.iso" | cut -f1))"
}

build_disk() {
    ensure_kernel
    log "Building FAT16 service disk"
    k1k_make disk
    cp "${SRC_DIR}/build/disk.img" "${OUT_DIR}/k1os-k1k-disk.img"
    local warp_src="$(find_warp)"
    (cd "${warp_src}" && git rev-parse --short HEAD 2>/dev/null || echo unknown) > "${OUT_DIR}/WARP_COMMIT"
    if [ -x "${SRC_DIR}/build/warp/build/warp" ]; then
        "${SRC_DIR}/build/warp/build/warp" --version > "${OUT_DIR}/WARP_VERSION"
    else
        echo unknown > "${OUT_DIR}/WARP_VERSION"
    fi
    printf 'K1OS on K1K %s (%s)\nWARP %s (%s), target k1k-x86_64\nServices under /SVC are staged by WARP and started by fs at boot\n' \
        "$(cat "${OUT_DIR}/K1K_VERSION")" "$(cat "${OUT_DIR}/K1K_COMMIT")" \
        "$(cat "${OUT_DIR}/WARP_VERSION")" "$(cat "${OUT_DIR}/WARP_COMMIT")" > "${OUT_DIR}/README.TXT"
    mcopy -o -i "${OUT_DIR}/k1os-k1k-disk.img" "${OUT_DIR}/README.TXT" ::/README.TXT
    log "Disk: ${OUT_DIR}/k1os-k1k-disk.img (WARP $(cat "${OUT_DIR}/WARP_VERSION") @ $(cat "${OUT_DIR}/WARP_COMMIT"))"
}

build_k1fs_disk() {
    ensure_kernel
    log "Building K1FS native data disk"
    k1k_make k1fs-disk
    cp "${SRC_DIR}/build/k1fs.img" "${OUT_DIR}/k1os-k1k-k1fs.img"
    log "K1FS disk: ${OUT_DIR}/k1os-k1k-k1fs.img ($(du -sh "${OUT_DIR}/k1os-k1k-k1fs.img" | cut -f1))"
}

# Boot the K1OS ISO's autotest entry headless; K1K exits QEMU with 33 on success.
# Uses scratch copies of the FAT16 and K1FS disks so the release media stay
# clean while the test still verifies real NVMe persistence after QEMU exits.
# The host-side k1srv probe fetches http://127.0.0.1:${K1SRV_PORT}/status and
# /k1fs from the ring-3 HTTP server inside K1OS through the hostfwd rule.
run_test() {
    [ -f "${OUT_DIR}/k1os-k1k.iso" ] || build_iso
    [ -f "${OUT_DIR}/k1os-k1k-disk.img" ] || build_disk
    [ -f "${OUT_DIR}/k1os-k1k-k1fs.img" ] || build_k1fs_disk
    [ -f "${SRC_DIR}/tools/k1srv-probe.sh" ] || sync_source
    log "Boot test in QEMU (4 CPUs, NVMe FAT16 + K1FS, virtio-net, k1srv on :${K1SRV_PORT})"
    cp "${OUT_DIR}/k1os-k1k-disk.img" "${OUT_DIR}/k1os-k1k-disk-test.img"
    cp "${OUT_DIR}/k1os-k1k-k1fs.img" "${OUT_DIR}/k1os-k1k-k1fs-test.img"
    sed 's/^timeout: 3/timeout: 0\ndefault_entry: 2/' "${OUT_DIR}/limine.conf" > "${OUT_DIR}/limine-test.conf"
    (cd "${SRC_DIR}" && sh tools/mkiso.sh "${OUT_DIR}/k1k.elf" "${OUT_DIR}/limine-test.conf" "${OUT_DIR}/k1os-k1k-test.iso")
    # KVM passes the host CPU through (RDRAND/INVTSC/RDTSCP included when the
    # hardware has them); TCG needs the flags spelled out for RTC + RDRAND.
    local kvm="-cpu qemu64,+invtsc,+rdtscp,+rdrand"
    [ -w /dev/kvm ] && kvm="-enable-kvm -cpu host"
    rm -f "${OUT_DIR}/serial.log"
    "${SRC_DIR}/tools/k1srv-probe.sh" start "${OUT_DIR}" "${K1SRV_PORT}" "${K1SRV_UDP_PORT}"
    set +e
    timeout 120 qemu-system-x86_64 -M q35 ${kvm} -cdrom "${OUT_DIR}/k1os-k1k-test.iso" -boot d \
        -display none -serial "file:${OUT_DIR}/serial.log" -no-reboot \
        -device isa-debug-exit,iobase=0xf4,iosize=0x04 \
        -drive "file=${OUT_DIR}/k1os-k1k-disk-test.img,if=none,format=raw,id=nvme0" \
        -device nvme,drive=nvme0,serial=K1OS-NVME-0001 \
        -drive "file=${OUT_DIR}/k1os-k1k-k1fs-test.img,if=none,format=raw,id=nvme1" \
        -device nvme,drive=nvme1,serial=K1OS-K1FS-0001 \
        -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${K1SRV_PORT}-:8080,hostfwd=udp:127.0.0.1:${K1SRV_UDP_PORT}-:8081" \
        -device virtio-net-pci,netdev=net0,disable-legacy=on ${QEMUFLAGS}
    local status=$?
    "${SRC_DIR}/tools/k1srv-probe.sh" stop "${OUT_DIR}"
    set -e
    tail -n 30 "${OUT_DIR}/serial.log"
    [ "$status" -eq 33 ] || die "boot test failed (qemu exit ${status})"
    grep -q "started 'hello' from /SVC/HELLO.ELF" "${OUT_DIR}/serial.log" || die "fs did not start services from /SVC"
    grep -q "fs\] blk flush: ok" "${OUT_DIR}/serial.log" || die "NVMe FLUSH barrier probe failed"
    grep -q "net\] dhcp: leased 10.0.2.15" "${OUT_DIR}/serial.log" || die "virtio-net DHCP lease failed"
    grep -qE "net\] ping 10\.0\.2\.2: reply, [0-9]+ bytes, [0-9]+ us" "${OUT_DIR}/serial.log" || die "virtio-net gateway ping RTT failed"
    grep -q "net\] virtio-net MSI-X bound" "${OUT_DIR}/serial.log" || die "virtio-net MSI-X interrupt binding failed"
    grep -q "net\] route/reassembly self-test: ok" "${OUT_DIR}/serial.log" || die "IPv4 routing/reassembly self-test failed"
    grep -q "k1fs\] mounted K1FS" "${OUT_DIR}/serial.log" || die "k1fs service did not mount K1FS volume"
    grep -q "k1fscheck: utf8/list2: ok" "${OUT_DIR}/serial.log" || die "k1fscheck UTF-8/LIST2 check failed"
    grep -q "k1fscheck: cross-dir activate/rmdir: ok" "${OUT_DIR}/serial.log" || die "k1fscheck cross-dir rename/rmdir check failed"
    grep -q "k1fscheck: warp store activate/rollback: ok" "${OUT_DIR}/serial.log" || die "k1fscheck WARP store activate/rollback check failed"
    grep -q "warp-init: signed /SVC/SVC.IDX: ok" "${OUT_DIR}/serial.log" || die "warp-init Ed25519 index signature check failed"
    grep -q "warp-init: tampered index: refused" "${OUT_DIR}/serial.log" || die "warp-init tampered index self-check failed"
    grep -qE "warp-init: verified [0-9]+/[0-9]+ services \(0 mismatches\)" "${OUT_DIR}/serial.log" || die "warp-init /SVC hash verification failed"
    grep -q "warp-init: trial-boot rollback guard: ok" "${OUT_DIR}/serial.log" || die "warp-init trial-boot rollback guard failed"
    grep -q "warp-init: online check skipped (offline)" "${OUT_DIR}/serial.log" || die "warp-init offline fallback check failed"
    grep -q "chello: done" "${OUT_DIR}/serial.log" || die "libc chello check failed"
    grep -q "rtc\] " "${OUT_DIR}/serial.log" || die "CMOS RTC was not latched at boot"
    grep -q "chello: rtc/rng: ok" "${OUT_DIR}/serial.log" || die "libc time() + kernel entropy check failed"
    grep -q "chello: posix/env/clock: ok" "${OUT_DIR}/serial.log" || die "libc POSIX fd/env/clock check failed"
    grep -q "chello: mmap/large-malloc: ok" "${OUT_DIR}/serial.log" || die "libc page-backed mmap/large-malloc check failed"
    grep -q "chello: getpid: ok" "${OUT_DIR}/serial.log" || die "libc getpid check failed"
    grep -q "chello: proc-api: ok" "${OUT_DIR}/serial.log" || die "libc posix_spawn/waitpid/kill check failed"
    grep -q "chello: posix-dir-cwd: ok" "${OUT_DIR}/serial.log" || die "libc POSIX dirent/cwd/sleep check failed"
    grep -q "chello: posix-v4: ok" "${OUT_DIR}/serial.log" || die "libc POSIX v4 strtok_r/qsort/getopt/strftime/libgen check failed"
    grep -q "chello: posix-v5: ok" "${OUT_DIR}/serial.log" || die "libc POSIX v5 strtol*/realpath/fseek/ungetc/sscanf/fnmatch check failed"
    grep -qE "sched\] ring-3 preemption \(ret_from_user\): ok \([1-9][0-9]* preempts\)" "${OUT_DIR}/serial.log" || die "ring-3 arbitrary preemption (ret_from_user) check failed"
    grep -q "k1srv\] k1srv: listening on tcp :8080" "${OUT_DIR}/serial.log" || die "k1srv did not listen on tcp :8080"
    grep -q "k1srv\] k1srv: listening on udp :8081" "${OUT_DIR}/serial.log" || die "k1srv did not listen on udp :8081"
    [ -f "${OUT_DIR}/k1srv-probe.ok" ] || die "host probe could not fetch HTTP /status,/k1fs,/metrics,/dmesg and UDP PING from k1srv inside K1OS"
    "${SRC_DIR}/build/mkfs-k1fs" verify "${OUT_DIR}/k1os-k1k-k1fs-test.img" || die "K1FS persistence verification failed"
    rm -f "${OUT_DIR}/k1os-k1k-disk-test.img" "${OUT_DIR}/k1os-k1k-k1fs-test.img" "${OUT_DIR}/k1srv-probe.ok"
    log "Boot test passed (NVMe FAT16 + K1FS WARP store + K1FS-CRYPT slice 2 ring-3 unlock + warp-init step 1/2 + kernel klog/dmesg + sh v9 lists/test/diff/source + arch/ layer + ret_from_user + net v3 MSI-X/UDP/INFO/SOCKS + POSIX libc v5 + CMOS RTC/RDRAND + k1srv :8080/metrics/dmesg/:8081)"
}

mkdir -p "${OUT_DIR}"
case "${1:-all}" in
    kernel)    build_kernel ;;
    iso)       build_iso ;;
    disk)      build_disk ;;
    k1fs-disk) build_k1fs_disk ;;
    test)      run_test ;;
    all)       build_kernel; build_iso; build_disk; build_k1fs_disk; run_test ;;
    *)         die "unknown step: $1" ;;
esac
