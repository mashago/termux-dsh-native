# Rewrite set: 0.4.0-rc.2

Opt in from a checkout with `bash install.sh --dsh-version 0.4.0-rc.2` on a
fresh Termux install. The default set for existing users is unchanged. Back up
`~/.dsh` before upgrading: workspace and schedule data migrated by newer dsh
versions may not be readable by older releases. Runtime rollback alone does
not revert those changes.

- Tested with the official Linux arm64 Node 24.24.0 build on Termux glibc 2.44.
- `dsh-attachment-local` still opens `/data/data` while syncing ancestors of
  the attachment store. Reuse only `att-durability` from the 0.2.2-rc.2 set.
- The fixed-token rewrite now targets `dsh-host-authentication-token`.
  Existing `etc/web-token` files keep the same token after upgrade. Use
  `start_dsh.sh status` for the managed service, even after log rotation.

To exercise storage after installation without accessing live sessions:
this calls `commitPreparedImageFile` with a fresh attachment home. Staging
calls `ensureDurableHome` before publication and deduplication, so it also
exercises the ancestor walk on Termux.

```sh
root="${DSH_ROOT:-$HOME/.local/opt/dsh}"
DSH_ROOT="$root" LD_PRELOAD="$root/lib/libdsh-termux-native-link.so" \
  "$root/node/bin/node" "$root/tools/sets/0.4.0-rc.2/smoke-attachment.mjs"
```
