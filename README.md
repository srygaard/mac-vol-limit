# vol-limit

Limits the output volume % of an audio device on macOS. Useful for BT headphones that can get dangerously loud.

The process only wakes when there is a volume change (no polling) and uses the lowest scheduling prioity.

## Configuration

Set the device and the cap in `~/.config/vol-limit/config`:

- `device_name = *`: apply to all audio output devices
- `max = 100`: limit the output volume to this percentage

## Install (runs at login)

```sh
make install
```

## Security

`vol-limit` runs with no network permissions in the App Sandbox. It only has read access to it's own config. It does not run as root.

See ([signing/vol-limit.entitlements](signing/vol-limit.entitlements)) for permissions.

## Development

This builds with `swiftc` and the Command Line Tools are enough.

```sh
make status      # launchd state
make logs        # tail ~/Library/Logs/vol-limit.log
make uninstall   # stop and remove (keeps the config, log and sandbox container)
make purge       # uninstall, and remove the config, log and sandbox container
make run         # run it
```

