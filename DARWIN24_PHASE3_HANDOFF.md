# Darwin 24 Phase 3 handoff

## Scope
Phase 3.2 single-user boot-arg plumbing, Phase 3.3 maintenance console shell, and Phase 3.4 minimal rc script are implemented and verified. Phase 3.5 ConsoleShell controlling-terminal setup is implemented and verified.

## Phase 3.2 implementation
- `tools/efiloader/src/loader.c`: propagate an explicit `-s` token from EFI `LoadOptions` into the kernel command line. The custom loader previously used a hardcoded command line and dropped shell flags.
- `tools/bootlab/boot.py`: add the documented `single` boot mode and an optional `--command` serial hook; default boots are unchanged.
- `tools/bootlab/run.sh`: update usage text for the new mode.
- Existing xnu `bsd_init.c` / `kern_exec.c` behavior already maps `-s` to `RB_SINGLE` and passes `-s` to init; no kernel source change was needed.
- Normal boot is unchanged unless `-s` is explicitly supplied.
- `DARWIN24_PLAN.md`: mark 3.2 complete.

## Phase 3.2 verification
- Kernel rebuild succeeded: `new_kernel.development` 25,985,200 bytes; `stripped_kernel.development` 20,045,056 bytes. The build emitted 729 compiler warnings plus linker warnings.
- Single-image closure gate passed.
- `tools/bootlab/work/serial_single.log`: launchd reports `started up in single-user mode`; the kernel handoff command line ends in `-s`.
- Normal `full` boot: no `-s` in the kernel handoff and launchd starts without the single-user suffix.
- Both QEMU runs exited through the harness alive-tick criterion (`exit 1`), with zero panic/trap lines.

## Phase 3.3
- `BSD/sbin/launchd/launchd.c`: call the existing `init_pre_kevent(sflag)` path only for PID 1 with explicit `-s`.
- `BSD/sbin/launchd/init/init.c`: enable the `/dev/console` setup in `single_user()`.
- No new daemon, plist, service, or static init replacement was added.
- `DARWIN24_PLAN.md`: mark 3.3 complete.
- Single-user serial proof: `# echo SHELL_ROUNDTRIP; id; ps`, `SHELL_ROUNDTRIP`, and a returned prompt. `id` and `ps` are absent from the minimal image.
- Normal full boot retains the existing launchd startup path without the single-user suffix.

## Phase 3.4 (current)
- `BSD/etc/rc`: real shell script sets hostname `ravyn`, runs `mount -a` when `/etc/fstab` exists, explicitly skips swap, logs each step, and exits 0.
- `BSD/etc/fstab`: comments only; the FAT32 root is already mounted, with no additional filesystem or swap devices.
- Boot manifests stage those files plus repo-built `work/hostname` and `work/mount`; GUI manifest generation uses the same file-backed entries.
- `BSD/sbin/launchd/launchd.c`: PID 1 now enters `init_pre_kevent(sflag)` for normal boot too; `-s` still selects the single-user branch.
- Verification: full serial lines 533-540 show `rc: complete`; direct single-user proof shows `SHELL_ROUNDTRIP` and a returned prompt. Both harness runs exited 1 with zero panic/trap lines.

## Launchctl tech debt (2026-12-28)
- Rebuilt the vendored `BSD/bin/launchctl/launchctl.c` using
  `cd /Users/max/Projects/ravynos && tools/bootlab/build_dynutils.sh launchctl`.
  Output: `tools/bootlab/work/launchctl_dyn`, 35,592 bytes; `LC_MAIN` present,
  and the shape check reported 101 undefined symbols resolved by the closure.
- Staged `/bin/launchctl`, `/usr/lib/libjansson.dylib`, and
  `/usr/lib/system/libutil.dylib` in `tools/bootlab/manifest.json` and
  `manifest_cpmv.json`; the GUI generator's existing entries are conditional to
  avoid duplicates. Image command:
  `cd /Users/max/Projects/ravynos && tools/bootlab/run.sh mkimage`.
  The first attempt was refused for missing `libutil.dylib`; after staging it,
  the closure gate passed and `verify OK` reported 56 files.
- Single-user serial proof used:
  `cd /Users/max/Projects/ravynos && python3 tools/bootlab/boot.py --img tools/bootlab/work/boot.img --mode single --command $'/bin/launchctl list; echo LAUNCHCTL_RC=$?; /bin/ls /bin/launchctl; echo LS_RC=$?'`
  Observed:
  ```
  launchctl: Error getting job list: Permission denied
  LAUNCHCTL_RC=71
  /bin/launchctl
  LS_RC=0
  ```
  The binary is present and executes; `list` has no job-list output in this
  single-user environment because it gets `Permission denied`.
- Normal regression command:
  `cd /Users/max/Projects/ravynos && tools/bootlab/run.sh full`.
  Observed `Bootstrap complete`, `rc: complete`, zero panic/trap lines, and
  harness exit 1 (no alive ticks). The minimal image still reports
  `WindowServer ... No such file or directory`; unrelated to launchctl.

## Phase 3.5 curated LaunchDaemons (2026-12-28)

- Included one job: `System/Library/LaunchDaemons/com.ravynos.ConsoleShell.json`, sourced from
  `SystemLibrary/LaunchDaemons/com.ravynos.ConsoleShell.json`; it runs the real `/bin/sh` on
  `/dev/console`. No closed Apple service is required.
- Excluded: graphics/WindowServer (the baseline plist remains but its executable is absent),
  log/asl/backup/download and other speculative daemons; no fake services were added.
- Wired through `SystemLibrary/LaunchDaemons/Makefile`, `tools/bootlab/manifest_cpmv.json`,
  and `tools/bootlab/manifest.json`; GUI generation inherits the cpmv entry.

- Image rebuild: `cd /Users/max/Projects/ravynos && tools/bootlab/run.sh mkimage`
  observed `closure_check: PASS`, `unstaged dependencies: 0`, and
  `verify OK: 57 files, 72 tree entries, all content hashes match`.

- Normal boot: `cd /Users/max/Projects/ravynos && tools/bootlab/run.sh full`
  exited 1 (no alive ticks), with zero panic/trap lines. Exact serial evidence:
  ```
  Loading job: com.ravynos.ConsoleShell.json: com.apple.launchd                1         com.apple.launchd                                                1         SUBMIT: label=com.ravynos.ConsoleShell type=single err=0 (Undefined error: 0)
  com.apple.launchd                5        com.ravynos.ConsoleShell                                         0         SPAWN: exec=/bin/sh argv0=/bin/sh prog=(spawnp)
  sh: can't access tty; job control turned off
  # -=- rc complete -=-
  rc: complete
  ```

- Single-user proof command:
  `cd /Users/max/Projects/ravynos && python3 tools/bootlab/boot.py --img tools/bootlab/work/boot.img --mode single --command $'echo SHELL_ROUNDTRIP; exit\n'`
  Exact selected output:
  ```
  # echo SHELL_ROUNDTRIP; exit
  SHELL_ROUNDTRIP
  ```

- Controlling-terminal completion: `SystemLibrary/LaunchDaemons/com.ravynos.ConsoleShell.json` sets
  `ControllingTerminal=true` and `RunAtLoad=true`; `BSD/sbin/launchd/core.c`
  adds the per-job option and explicit `TIOCSCTTY` after descriptor setup.
- Rc race handling in `BSD/sbin/launchd/init/init.c` was retained.
- Verification: launchd rebuild PASS; image closure/hash PASS
  (`57 files, 72 tree entries`); normal boot produced `STDIN_IS_TTY`,
  `NORMAL_SHELL_OK`, and `rc: complete` without a tty diagnostic;
  single-user produced `SINGLE_STDIN_IS_TTY` and `SINGLE_USER_OK`.
- Historical Phase 3.5 gaps are superseded by the final verification below;
  WindowServer is still absent.


## Phase 3 exit verification (2026-12-29)


- Diagnosis: `launchctl list` -> liblaunch `vproc_mig_ipc_request` (`GetJobs`) ->
  launchd MIG demux records caller creds (`runtime.c` `launchd_mig_demux` /
  `runtime_record_caller_creds`) -> `job_mig_ipc_request` -> `ipc_process_msg` ->
  `ipc_process_command`; `job_mig_intran2` resolved the caller PID to an anonymous
  job via `jobmgr_find_by_pid(..., true)`, and the old non-anonymous-uid0-only gate
  returned `EACCES` at `ipc.c:630`. The fix allows recorded MIG caller `euid == 0`
  while retaining the existing non-anonymous uid0 case.

- Build commands (both exited 0):
  `cd /Users/max/Projects/ravynos && tools/bootlab/build_launchd.sh`
  `cd /Users/max/Projects/ravynos && tools/bootlab/build_dynutils.sh launchctl ps`
  Observed: `work/launchd` 442,872 bytes; `work/launchctl_dyn` 35,592 bytes
  (101 undefined symbols); `work/ps_dyn` 57,488 bytes (77 undefined symbols).
- Image command:
  `cd /Users/max/Projects/ravynos && tools/bootlab/run.sh mkimage`
  Observed: `closure_check: PASS`; `verify OK: 58 files, 73 tree entries,
  all content hashes match`.
- Full regression command:
  `cd /Users/max/Projects/ravynos && tools/bootlab/run.sh full`
  Observed: harness exit 1 (no alive ticks), `panic/trap lines: 0`;
  serial contains `rc: complete` and no `can't access tty`. The required
  `run.sh full` was run; its serial log was later overwritten by the final normal
  hook and preserved at `/tmp/ravyn_serial_full_runsh.log`.
- Normal console command:
  `cd /Users/max/Projects/ravynos && python3 tools/bootlab/boot.py --img tools/bootlab/work/boot.img --mode full --window 210 --command $'test -t 0 && echo STDIN_IS_TTY; /bin/launchctl list; echo LAUNCHCTL_RC=$?; /bin/ps -ax; echo PS_AX_RC=$?; echo NORMAL_SHELL_OK\n'`
  Observed selected output:
  ```
  STDIN_IS_TTY
  PID      Status   Label
  10       0        0x7fe1c0c05f40.anonymous.launchctl
  8        0        com.ravynos.ConsoleShell
  7        0        com.ravynos.WindowServer
  2        0        com.apple.launchctl.System
  LAUNCHCTL_RC=0
    1 ??         0:01.14 /sbin/launchd
    2 ??         0:00.40 /bin/launchctl bootstrap -S System
    7 ??         0:00.07 /sbin/launchd
    8 ??         0:00.46 /bin/sh
   11 ??         0:00.26 /bin/ps -ax
  PS_AX_RC=0
  NORMAL_SHELL_OK
  ```
- Single-user command:
  `cd /Users/max/Projects/ravynos && python3 tools/bootlab/boot.py --img tools/bootlab/work/boot.img --mode single --command $'/bin/launchctl list; echo LAUNCHCTL_RC=$?; /bin/ps; echo PS_RC=$?; echo SINGLE_USER_OK\n'`
  Observed selected output:
  ```
  PID      Status   Label
  4        0        0x7fe41c405900.anonymous.sh
  5        0        0x7fe41c405670.anonymous.launchctl
  2        0        com.apple.launchctl.System
  LAUNCHCTL_RC=0
    4 ??         0:00.49 -sh
    6 ??         0:00.30 /bin/ps
  PS_RC=0
  SINGLE_USER_OK
  ```
- Plain `ps` is tty-filtered (it showed only the shell/ps). The required PID 1 proof
  used:
  ```sh
  cd /Users/max/Projects/ravynos && python3 tools/bootlab/boot.py --img tools/bootlab/work/boot.img --mode single --window 210 --command $'test -t 0 && echo SINGLE_STDIN_IS_TTY; /bin/launchctl list; echo LAUNCHCTL_RC=$?; /bin/ps -ax; echo PS_AX_RC=$?; echo SINGLE_USER_OK\n'
  ```
  ```text
  PID      Status   Label
  4        0        0x7fe52d405710.anonymous.sh
  6        0        0x7fe52d405480.anonymous.launchctl
  2        0        com.apple.launchctl.System
  LAUNCHCTL_RC=0
    1 ??         0:01.14 /sbin/launchd -s
    2 ??         0:00.36 /bin/launchctl bootstrap -S System
    4 ??         0:00.43 -sh
    7 ??         0:00.27 /bin/ps -ax
  PS_AX_RC=0
  SINGLE_USER_OK
  ```
- Remaining gaps: WindowServer is still absent (`ret=2 (No such file or
  directory)` in the minimal image); this is unrelated to launchctl/ps. QEMU's
  TCG PCID/TSC-deadline feature warnings were emitted; no panic/trap lines were
  observed. No commit or push was performed; unrelated dirty paths were left
  untouched.

## Remaining / workspace
- No known launchctl/ps gaps remain; WindowServer remains absent from the minimal image.
- No commit or push was performed. Unrelated dirty paths were left untouched.

## Phase 4.1 AHCI kext transition (2026-12-29)

- Removed the built-in `ahci_block.c` compile/link inputs and `bsd_init.c`
  controller/root shortcut; restored the msdosfs declaration. The default path
  now uses the existing `RavynAHCIPort` IOKit kext exactly once.
- Added `RavynAHCIPort` to the default kext build, prelink candidates, and GUI
  manifest staging. `run.sh full` regenerates `--kexts` after kernel relink so
  image selection cannot silently choose the stripped payload.
- Verification commands used:
  ```sh
  cd /Users/max/Projects/ravynos && python3 tools/bootlab/kernel_build.py
  cd /Users/max/Projects/ravynos && bash tools/bootlab/build-libraries.sh --kexts
  cd /Users/max/Projects/ravynos && tools/bootlab/run.sh mkimage
  cd /Users/max/Projects/ravynos && tools/bootlab/run.sh full
  ```
  `run.sh full` repeats the kernel/kext rebuild and then boots the image.
- Image gate: `closure_check: PASS`; `verify OK: 58 files, 73 tree entries,
  all content hashes match`.
- Normal serial evidence:
  ```text
  [kext] com.ravynos.driver.RavynAHCIPort started (0x0)
  Got boot device = IOService:/ACPIPlatformExpert/pci/AppleI386PCI/pci8086,2922@1F,2/RavynAHCIPort/disk0@0/IOBlockStorageDriver/ATA QEMU HARDDISK Media/IOGUIDPartitionScheme/Untitled 1@1
  BSD root: disk0s1, major 22, minor 1
  root_device on / (msdos, local)
  rc: complete
  ```
- Direct normal hook observed `STDIN_IS_TTY`, `LAUNCHCTL_RC=0`,
  `PS_AX_RC=0`, and `NORMAL_SHELL_OK`; harness exit `0`, with zero panic/trap
  lines. Its final `alive tick` was a sentinel for the harness.
- Required single-user command:
  ```sh
  cd /Users/max/Projects/ravynos && python3 tools/bootlab/boot.py --img tools/bootlab/work/boot.img --mode single --window 210 --command $'test -t 0 && echo SINGLE_STDIN_IS_TTY; /bin/launchctl list; echo LAUNCHCTL_RC=$?; /bin/ps -ax; echo PS_AX_RC=$?; echo SINGLE_USER_OK\n'
  ```
  Observed `SINGLE_STDIN_IS_TTY`, `LAUNCHCTL_RC=0`, `PS_AX_RC=0`, and
  `SINGLE_USER_OK`. Harness exit `1` because it counts `alive tick` lines;
  zero panic/trap lines were observed.
- Remaining gaps: only QEMU q35 AHCI/root FAT32 was boot-tested; other
  ATA/AHCI controllers and Phase 4.2 general BOOTKC loading remain separate.
  WindowServer is still absent from the minimal image (`ret=2`), unrelated to
  AHCI. No commit or push; unrelated dirty paths were left untouched.

## Phase 4.2 BOOTKC kext loading (2026-12-29)

- `mkimage.py` now distinguishes the raw kernel from the BOOTKC collection:
  `System/Library/Kernels/kernel.development` receives the stripped kernel,
  while `System/Library/KernelCollections/BootKernelExtensions.kc` receives
  `work/prelinked_kernel.development` (the plktool output with the kexts in
  `__PRELINK_INFO`). `--collection` can override the collection explicitly.
- `tools/efiloader/src/loader.c` boots from
  `\System\Library\KernelCollections\BootKernelExtensions.kc` instead of the
  standalone kernel. Provenance and closure checks now resolve the `.kc`
  entry to the prelinked payload as well.
- Verified on the rebuilt image:
  ```sh
  cd /Users/max/Projects/ravynos && tools/bootlab/build_applefree.sh
  cd /Users/max/Projects/ravynos && tools/bootlab/run.sh full
  cd /Users/max/Projects/ravynos && python3 tools/bootlab/boot.py --img tools/bootlab/work/boot.img --mode full --window 210 --command $'test -t 0 && echo STDIN_IS_TTY; /bin/launchctl list; echo LAUNCHCTL_RC=$?; /bin/ps -ax; echo PS_AX_RC=$?; echo NORMAL_SHELL_OK\n'
  cd /Users/max/Projects/ravynos && python3 tools/bootlab/boot.py --img tools/bootlab/work/boot.img --mode single --window 210 --command $'test -t 0 && echo SINGLE_STDIN_IS_TTY; /bin/launchctl list; echo LAUNCHCTL_RC=$?; /bin/ps -ax; echo PS_AX_RC=$?; echo SINGLE_USER_OK\n'
  ```
- Image hashes in `work/boot.img.digests` prove the two payloads are distinct:
  `BootKernelExtensions.kc` is 23,226,888 bytes / sha256
  `d33d8906...a455c`, matching `work/prelinked_kernel.development`;
  `Kernels/kernel.development` is 19,970,568 bytes / sha256
  `13052fb7...bb8164`, matching `work/stripped_kernel.development`.
- Serial evidence:
  ```text
  RL: opened kernel
  RL: segs=12 base=0x00100000 top=0x01777000 entry=0x001a8000
  RL: HANDOFF eax=0x01781000 target=0x001a8000
  [kext] startup: prelinkInfo=57344 kexts=31
  [kext] com.ravynos.driver.RavynAHCIPort started (0x0)
  Got boot device = IOService:/ACPIPlatformExpert/pci/AppleI386PCI/pci8086,2922@1F,2/RavynAHCIPort/disk0@0/IOBlockStorageDriver/ATA QEMU HARDDISK Media/IOGUIDPartitionScheme/Untitled 1@1
  BSD root: disk0s1, major 22, minor 1
  root_device on / (msdos, local)
  rc: complete
  ```
  The BOOTKC boot contains no `can't perform kext scan` or `no kext summary`
  lines. Direct normal and single-user hooks both observed `STDIN_IS_TTY`,
  `LAUNCHCTL_RC=0`, `PS_AX_RC=0`, and their success sentinels
  (`NORMAL_SHELL_OK` / `SINGLE_USER_OK`), with zero panic/trap lines. The
  harness exits `1` because it expects dynamic-image `alive tick` lines.
- Remaining gaps: the collection is the classic prelinked-kernel format
  (`MH_EXECUTE` with `__PRELINK_INFO`), not an `MH_FILESET` kextmap; the
  prelinked path already supplies kext summaries, so no `kextd` or separate
  kextmap is needed for this bring-up image.
