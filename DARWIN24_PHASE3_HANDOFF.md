# Darwin 24 Phase 3 handoff

## Scope
Phase 3.2 single-user boot-arg plumbing, Phase 3.3 maintenance console shell, and Phase 3.4 minimal rc script are implemented and verified.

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

## Remaining / workspace
- `/bin/launchctl` returns `ENOENT` in the current default image in both modes; it was not changed for this shell proof.
- No commit or push was performed. Unrelated dirty paths were left untouched.
