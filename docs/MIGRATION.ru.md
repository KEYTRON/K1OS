# Руководство по интеграции ядра (K1K и legacy Linux)

Язык: [English (основной)](MIGRATION.md) | Русский

> Файл сохраняет имя `MIGRATION.ru.md` для обратной совместимости.
> Первое поколение K1OS по умолчанию загружается на собственном ядре
> **[K1K](https://github.com/KEYTRON/K1K)** (`KERNEL=k1k`); стек Linux 7.0
> поколения 0 остаётся доступным как legacy-профиль (`KERNEL=linux`) и
> используется в контейнерном образе.

## Позиционирование K1OS

K1OS поэтапно переходит от поколения 0 на Linux к нативной ОС поколения 1 на
базе собственного гибридного capability-микроядра **K1K** (Rust `no_std`,
x86_64, Limine BIOS + UEFI) и собственного пакетного менеджера
**[WARP](https://github.com/KEYTRON/WARP)**.

- **K1K** владеет планировщиком, адресными пространствами, эндпоинтами IPC,
  уведомлениями и таблицами капабилити.
- **Всё остальное работает в ring 3** как изолированные сервисы под присмотром
  супервизора: драйверы NVMe (`blk`, `blk1`), клавиатура PS/2 (`kbd`),
  `virtio-net` + TCP/IP/DHCP/DNS (`net`), файловый сервер загрузочного тома
  FAT16 (`fs`), сервис нативной crash-safe ФС K1FS (`k1fs`), shell (`sh` v2,
  два тома `/` + `/k1fs`), HTTP-сервер статуса (`k1srv` на :8080) и
  C-программы поверх freestanding libc + BearSSL + подмножества libcurl.
  Ядро также фиксирует при загрузке CMOS RTC и энтропию RDRAND/GETRANDOM
  (сисколлы 30/31, libc `time()`).

## Зоны ответственности: K1K vs K1OS vs WARP

| Репозиторий | Ответственность |
|-------------|-----------------|
| **K1K** (`KEYTRON/K1K`) | Привилегированное ядро, ABI сисколлов, рантайм ring 3 (`k1k-rt`), встроенные драйверы (`kbd`, `blk`, `net`, `k1fs`, `fs`), freestanding libc (`libc/`, BearSSL, `libk1kcurl`), формат K1FS и хост-тесты |
| **K1OS** (`KEYTRON/K1OS`) | Сборка загрузочных носителей (`scripts/build-k1k.sh`), ISO с брендингом K1OS, подготовка NVMe-образов (FAT16 `/SVC` + том K1FS), сквозные boot-тесты в QEMU, CI/релизы и legacy Linux-профиль (`KERNEL=linux`) |
| **WARP** (`KEYTRON/WARP`) | Подписанный формат пакетов и индексов, раскладка `/SVC` и `MANIFEST.TXT` под платформу `k1k-x86_64` (`warp --root … --platform k1k-x86_64 install`), целевой нативный пакетный менеджер внутри K1K |

Если `K1OS`, `K1K` и `WARP` лежат рядом, `scripts/build-k1k.sh` автоматически
использует `../K1K` и `../WARP` (переопределяется через `K1K_SOURCE_DIR` и
`WARP_SOURCE_DIR`).

## Архитектура загрузки и носителей (`KERNEL=k1k`, по умолчанию)

### 1. Конвейер загрузки
1. **Limine** (BIOS или UEFI) загружает `/boot/k1k` с образа `build/k1k/k1os-k1k.iso`.
2. **K1K** инициализирует PMM/VMM/растущую кучу, ACPI/APIC/HPET/TSC, SMP и
   запускает встроенные ring-3 сервисы:
   - `kbd` (клавиатура PS/2 через уведомление IRQ и капабилити на порты)
   - `blk` (первый контроллер NVMe — загрузочный том FAT16 `/SVC`)
   - `blk1` + `k1fs` (опциональный второй контроллер NVMe — нативный crash-safe
     том K1FS; у `k1fs` есть **только** капабилити на `blk1` и собственный
     эндпоинт запросов)
   - `net` (современный `virtio-net-pci` — ARP, IPv4, ICMP, DHCP, UDP/DNS, TCP)
   - `fs` (монтирует FAT16 через `blk`, проверяет барьер `blkproto::FLUSH`,
     читает `/SVC/MANIFEST.TXT` и запускает перечисленные сервисы строго с
     указанными капабилити)
3. **Супервизор** следит за сервисами и перезапускает упавшие задачи в ring 3
   без перезагрузки системы.

### 2. Разделение хранилища: FAT16 + K1FS
- **NVMe 0 (`k1os-k1k-disk.img`, FAT16)**: загрузочный и обменный том с
  `/SVC/*.ELF` и `/SVC/MANIFEST.TXT`, собираемый через WARP под `k1k-x86_64`.
- **NVMe 1 (`k1os-k1k-k1fs.img`, K1FS v1)**: нативный crash-safe copy-on-write
  том (A/B суперблоки, CRC32 метаданных, блоки 4 КиБ, экстенты, длинные UTF-8
  имена, атомарный cross-directory rename, барьер NVMe `FLUSH`). Целевое
  хранилище для WARP store и атомарной активации пакетов.

### 3. Команды сборки и проверки (`KERNEL=k1k`)

```bash
# Собрать ядро K1K (release) и ring-3 сервисы в build/k1k/
make kernel

# Собрать Limine ISO с брендингом K1OS
make iso

# Собрать FAT16-диск сервисов (/SVC через WARP) и том K1FS
make disk
make k1fs-disk

# Headless boot-тест в QEMU (4 CPU, NVMe FAT16 + K1FS, virtio-net)
# Проверяет RTC/RDRAND, k1srv HTTP :8080 через hostfwd (хост получает /status + /k1fs)
make test

# Интерактивный запуск в QEMU (KVM, serial в stdio)
# k1srv проброшен на http://127.0.0.1:18080/status и /k1fs (порт — K1SRV_PORT)
make qemu
```

## Legacy Linux-профиль (`KERNEL=linux`)

Профиль поколения 0 на Linux 7.0 (`initramfs -> system.squashfs + overlayfs ->
switch_root -> runit + fish + warp`) сохранён для контейнерного образа
(`ghcr.io/keytron/k1os`) и отладочных инструментов, пока нативный userspace K1K
дорастает до полного паритета.

```bash
make KERNEL=linux kernel rootfs iso
make KERNEL=linux qemu
make image
```

## Правила интеграции

- Исходники K1K не дублируются в git K1OS: `scripts/build-k1k.sh` синхронизирует
  `../K1K` в `build/k1k/src` и фиксирует `K1K_VERSION`, `K1K_COMMIT`,
  `WARP_VERSION` и `WARP_COMMIT` в `/README.TXT` диска и артефактах CI.
- Нельзя смешивать старый `build/k1k/k1k.elf` с новым коммитом K1K:
  `ensure_kernel` сверяет `K1K_COMMIT` перед сборкой ISO и дисков.
- Каждая новая подсистема K1K, подключаемая в K1OS (диски, сеть, K1FS, WARP),
  должна проверяться в `make test` (`scripts/build-k1k.sh`).

## Лицензия

Apache License 2.0 — см. `LICENSE`.
