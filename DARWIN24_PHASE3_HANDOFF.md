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
- Remaining gaps: `launchctl list` remains limited by `Permission denied`
  in single-user mode; WindowServer is still absent.

## Remaining / workspace
- `launchctl list` remains limited by `Permission denied` in single-user mode;
  the binary itself is no longer missing.
- No commit or push was performed. Unrelated dirty paths were left untouched.
