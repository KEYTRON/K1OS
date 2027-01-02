# Дорожная карта K1OS

Стадия: 1.0.0-alpha.1

Этапы идут по порядку: `[x]` — сделано, `[ ]` — в планах. Текущий этап — первый незавершённый.

## Поколение 0: Linux-профиль
- [x] ISO на Linux 7.0 с busybox, runit и fish, загрузка через GRUB
- [x] `system.squashfs` с overlayfs: постоянный раздел или режим RAM
- [x] Пакетный менеджер WARP в составе системы
- [x] Контейнерный образ `ghcr.io/keytron/k1os`
- [x] Установщик на диск `k1os-install`
- [x] Пакеты Node.js и Tailscale

## Поколение 1: загрузка на своём ядре K1K
- [x] ISO на K1K, загрузка в BIOS и UEFI
- [x] Диск FAT16 с сервисами в `/SVC`
- [x] Boot-тест в CI на self-hosted раннерах лабы K1 (4 CPU, NVMe)
- [x] Первый релиз 1.0.0-alpha.1

## Сближение профилей
- [x] Файловый протокол в K1K, чтобы сервисы читали файлы сами
- [x] Сервисы K1OS приходят в `/SVC` пакетами WARP (платформа `k1k-x86_64`, WARP 0.4.12; диск собирается через `warp --root … --platform k1k-x86_64 install`)
- [x] Терминал и shell на K1K (сервис `sh`, `make test-shell` в K1K)
- [x] Сеть на K1K (`virtio-net-pci` в `scripts/build-k1k.sh`, `Makefile` и релизах; DHCP + ping проверяются в `make test`)
- [x] Нативный crash-safe том K1FS на K1K (`make k1fs-disk` → `k1os-k1k-k1fs.img` на втором NVMe, ring-3 сервис `k1fs`, проверка UTF-8/`LIST2`/cross-dir rename/`rmdir` и persistence в `make test`)
- [x] CMOS RTC (часы реального времени) + энтропия RDRAND/GETRANDOM на K1K (ядро фиксирует RTC при загрузке, сисколлы 30/31, libc `time()`; `chello: rtc/rng: ok` проверяется в `make test` и под KVM, и под TCG)
- [x] Серверный shell v9 на K1K (двухтомный VFS `/` + `/k1fs`, `SYS_TASK_LIST` `ps`/`free`, `SYS_DMESG` `dmesg [n]` кольцевой буфер ядра, `SYS_WAIT`/`SYS_KILL` и одноразовый запуск `run <path> [args...]`/`runbg`/`kill`, списки `;`/`&&`/`||` + `$?`, комментарии `#`, `source <script>`, `test`/`[ ]`, `diff`, `basename`/`dirname`, конвейеры `|`, перенаправление вывода `>`/`>>`, `find`, `cut`, `tr`, `sha256`, `which`, `true`/`false`, `grep -i/-v/-c`, `tail`, `sort -r`, `uniq -c`, `tee`, `seq`, `sleep`, `hostname`, `echo $VAR`, `df` (`STATFS`), `ifconfig` (`netproto::INFO`), `ss` (`netproto::SOCKS`), `env`/`export`, `hexdump`, статус `warp`, `resolve` через `?net`, `head`, `wc`, `date` и файловые операции)
- [x] Сетевой стек `net` v3: мультисокетный TCP `LISTEN`/`ACCEPT`, UDP-сокеты по IPC, таблица маршрутов IPv4 (LPM), сборка IPv4-фрагментов, прерывания MSI-X в `virtio-net`, серверная телеметрия `netproto::INFO`/`SOCKS` + `fsproto::STATFS` + `SYS_DMESG` и ring-3 сервер `k1srv` (HTTP `:8080` `/status`, `/k1fs`, `/metrics` JSON, `/dmesg` + UDP `:8081`, сквозная проверка в `make test` через `hostfwd`)
- [x] Нативный WARP store и атомарная активация/откат пакетов на K1FS (`/warp/{store,staging,active,prev}` на `nvme1`, двухтомный `/k1fs` VFS в `libc`, opt-in K1FS-CRYPT срезы 1–2 `Argon2id` + `ChaCha20-Poly1305` AEAD + ring-3 `k1fs` `Plain`/`Locked`/`Unlocked` с volatile-затиранием, проверяется в `make test` + `make test-k1fs-crypt` + `mkfs-k1fs verify`)
- [x] Проверка целостности `/SVC` и защищённые обновления при загрузке (`warp-init` шаг 1 офлайн Ed25519 + BearSSL SHA-256 всех `/SVC/*.ELF`, шаг 2 онлайн подписанный индекс + защита от отката + стейджинг на следующую загрузку + trial-boot rollback guard с безопасным офлайн-фолбэком, проверяется в `make test`)
- [x] Базовый POSIX-слой `libc` v5 (`open`/`read`/`write`/`lseek`/`close`/`stat`/`fstat`, `opendir`/`readdir`/`closedir`, `getcwd`/`chdir`/`access`/`isatty`/`sleep`/`usleep`/`nanosleep`, `poll`, `strtok_r`/`strcasecmp`/`strncasecmp`/`strndup`, heapsort `qsort`/`bsearch`, `getopt`, `gmtime_r`/`localtime_r`/`strftime`, `dirname`/`basename`, `strtol`/`strtoul`/`strtoll`/`strtoull`, `realpath`, `fseek`/`rewind`/`ferror`/`clearerr`/`ungetc`, `sscanf`/`vsscanf`, `fnmatch`, `argv`/`envp`, `getpid`, `posix_spawn`/`waitpid`/`kill`, `getenv`/`setenv`, `clock_gettime`/`gettimeofday`, POSIX-сокеты `socket()` поверх `netproto`, `mmap`/`munmap` и крупный `malloc` на прямых страницах) + HTTP/1.1 `chunked` и проверка X.509 CA (BearSSL + RTC) в `libc/curl` (проверяется в `make test`)
- [x] Вытеснение ring-3 задач в произвольной точке (`ret_from_user`) в K1K, доказано автотестом CPU-hog без syscall в `make test`
- [x] Нативный клиент WARP внутри K1K (`user/c/warp` в `/SVC/WARP.ELF`: загрузка подписанных `.warp`, проверка Ed25519 + SHA-256, распаковка RFC 1951/1952 gzip/ustar, атомарная установка/обновление/откат поверх K1FS)
- [x] Документация интеграции ядра (`docs/MIGRATION.md`, `docs/MIGRATION.ru.md`) под K1K

## Другие архитектуры
Сейчас K1OS собирается только под x86_64.
- [ ] Образ для aarch64: и на K1K, и в Linux-профиле
- [ ] Пакеты WARP для aarch64
- [ ] Apple Silicon
- [ ] RISC-V (riscv64) — когда появится реальная плата для тестов

## Позже
- [ ] Графическая среда K1DE (отложена до MVP)
