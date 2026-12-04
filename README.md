# Punkto for Droppy

A [Droppy](https://getdroppy.app) droplet that lists the menu bar apps
[Punkto](https://thaw.run/punkto) hid on the shelf and in the notch, the way the
Punkto Bar does below the menu bar: click one to open its menu. It also shows
and hides the apps on the menu bar, and opens the Punkto Bar or Punkto's panel,
from the shelf, its settings page or a keyboard shortcut. The panel shortcut
also reaches Punkto when it has no menu bar icon.

Punkto does the hiding. The droplet only sends it the `punkto://toggle`, `show`,
`hide`, `bar` and `panel` requests it accepts from any app, and `get-items` and
`open-item` for the list, so Punkto (macOS 27) has to be installed. Without it,
the droplet links to its download. A Punkto from before `get-items` still takes
the other requests; the droplet says the list needs a newer one.

`droppy://droplet/punkto/show` lists the hidden apps in the notch.

## Build

```bash
droppykit build      # .build/Punkto.droplet
droppykit validate
droppykit run        # the harness
```

The harness answers the droplet from a sample Punkto. `PUNKTO_SAMPLES=<n>` sets how
many apps it hides (9 by default), and `silent` gives a Punkto that never answers.

Built with [DroppyKit](https://gitlab.com/droppyformac1/droppykit).
