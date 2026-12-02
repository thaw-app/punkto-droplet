# Punkto for Droppy

A [Droppy](https://getdroppy.app) droplet that shows and hides the menu bar apps
[Punkto](https://github.com/thaw-app/Thaw/releases) hid, and opens the Punkto Bar
or Punkto's panel, from the shelf, its settings page or a keyboard shortcut. The
panel shortcut also reaches Punkto when it has no menu bar icon.

Punkto does the hiding. The droplet only sends it the `punkto://toggle`, `show`,
`hide`, `bar` and `panel` requests it already accepts from any app, so Punkto
(macOS 27) has to be installed. Without it, the droplet links to its download.

## Build

```bash
droppykit build      # .build/Punkto.droplet
droppykit validate
droppykit run        # the harness
```

Built with [DroppyKit](https://gitlab.com/droppyformac1/droppykit).
