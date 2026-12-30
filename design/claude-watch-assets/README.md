# Claude Watch assets

Use these files as they are. Do not redraw them.

| Folder | Use it for |
| --- | --- |
| `svg/still` | State icons that take the text colour (`currentColor`). Also the Reduce Motion versions. |
| `svg/still-color` | The same icons with the dark theme colours baked in |
| `svg/animated` | Working, needs you and done, looping. For the web UI, including inside the panel. |
| `svg/ui` | 16px interface icons, `currentColor` |
| `tray` | PNGs for the macOS menu bar, 18px and 36px (`@2x`) |
| `logo` | Logo, plus the app icon from version 1.0 |
| `tokens.css` | Colours, fonts and radii |

## Menu bar (tray)

The tray can't play SVG or CSS animation. Swap these PNG frames on a timer.

| State | Files | Frames | Time per frame |
| --- | --- | --- | --- |
| No sessions | `template/no-sessions` | 1 | still |
| Idle | `template/idle` | 1 | still |
| Working | `template/working-00` to `09` | 10 | 62 ms (125 ms uses less CPU, spins at half speed) |
| Needs you | `needs-you-00`, `01` | 2 | 500 ms |
| Done | `done-00` to `09` | 10 | 125 ms |
| Failed | `failed` | 1 | still |
| Limit reached | `limit-reached` | 1 | still |

- `template` images are black with transparency. Set them as template images so macOS colours them for the bar.
- The orange and red states must NOT be template images, or they lose their colour. Use `dark-bar` or `light-bar` to match the menu bar, which can be light even though the app is dark only.
- With Reduce Motion on, use the `-still` file and stop the timer.
- Load every frame once at launch. Stop the timer when the state is still.
