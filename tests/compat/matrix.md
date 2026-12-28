# Compatibility matrix

Status is evidence, not intent.  `PASS` means the boot gate in
`tools/bootlab/verify_compat.py` ran on that platform and every fixture
reported `rc=0`; `—` means untested and must not be read as supported.

| Platform | Boot/desktop | Fixtures | Firefox ESR | Notes |
|---|---|---|---|---|
| QEMU x86_64 (HVF / TCG) | PASS | PASS (27) | PROGRESS | Scripted `verify_compat.py` passes (`web_check: PASS`, `compat_check: PASS`, 27/27 fixtures incl. `openurl` & `layertest`, Firefox ESR 1024x768 render); `verify_wm.py` passed 30/30 (`corpses=0`) on committed `20bdf27baa` (pending re-run for uncommitted Batch 2). Interactive Firefox still hits a UI freeze with `[WS] sendInlineData failed ... 0x10000004`; see `firefox-blockers.md` and `AGENTS.md`. |
| Penryn 2008 (MacBook5,1 / MacBookPro5,x) | — | — | — | no hardware run yet |
| Nehalem 2009 (MacBookPro6,x) | — | — | — | no hardware run yet |
| Sandy Bridge 2011 (MacBookPro8,x) | — | — | — | no hardware run yet |
| Ivy Bridge 2012 (MacBookPro9,x) | — | — | — | no hardware run yet |
| Haswell 2013 (MacBookPro11,x) | — | — | — | no hardware run yet |
| Broadwell 2015 (MacBookPro12,1) | — | — | — | no hardware run yet |
| Skylake 2016 (MacBookPro13,x) | — | — | — | no hardware run yet |
| Kaby Lake 2017 (MacBookPro14,x) | — | — | — | no hardware run yet |

## Gate definitions

- **Boot/desktop** — `RAVYNOS_DESKTOP_READY`, zero `CORPSE`, Filer present,
  every prelinked kext started.
- **Fixtures** — `posix`, `malloczone`, `autorelease`, `plist`, `backup`,
  `passwd`, `accounts`, `cocoa`, `launch`, `pasteboard`, `net`, `icmp`,
  `tcp`, `dns`, `dns_external`, `download`, `openurl`, `foundation`, `dmesg`,
  `sandbox`, `perms`, `spinkill`, `printf`, `screeninfo`, `dictkeys`,
  `rcvtimeo`, `layertest`.
- **Firefox ESR** — unmodified 115.15.0esr opens page, renders text/images,
  navigates tabs, runs cleanly without crash or zombie child.
T2 Macs are out of scope.  Wi-Fi support is BCM4331/BCM4360 only; other
chipsets are listed unsupported rather than silently ignored.
