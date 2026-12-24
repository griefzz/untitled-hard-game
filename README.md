# Untitled Hard Game

A co-op side-scrolling puzzle platformer for three or more players, inspired by playing
Trine 2 on Hard with Hardcore turned on. A wizard, a knight and a thief work together,
mostly on purpose, and the level restarts when all of them are dead.

This is an early prototype with one grey test level.

## Ground rules

- **Co-op from day one.** The game needs at least three players, and there is no solo mode.
  Testing a level alone is only possible when running from Godot.
- **Controllers from day one.** Every feature has to work on a controller as well as on a
  keyboard and mouse.
- **It stays hard and a little janky.** Boxes hurt anyone they hit, whoever threw them.
- **No anti-cheat.** This is a game for friends.

## Setup

1. Install [Git LFS](https://git-lfs.com) and run `git lfs install` before you clone.
2. Download [Godot 4.7.2](https://github.com/godotengine/godot/releases/tag/4.7.2-stable).
   Use the standard version, not the .NET one. Everyone should use the same version.
3. Open `project.godot` in Godot and press F5.

## Testing alone

Choose **Test alone** in the menu, or open a level in the editor and press F6 to go straight
into it. Press Q or the right bumper to change hero.

## Playing together

Everyone needs Steam running. One player chooses **Host with Steam** and then **Invite
friends**. The game runs on the host's PC, so the run ends if the host leaves.

Until the game has its own Steam page it uses Valve's public test app, so Steam shows it
as "Spacewar".

## Controls

| Action | Controller | Keyboard and mouse |
|---|---|---|
| Move | Left stick | A and D |
| Aim | Right stick | Mouse |
| Jump | A | Space |
| Primary | Right trigger | Left click |
| Secondary | Left trigger | Right click |
| Menu | Start | Escape |
| Select or go back in a menu | A or B | Enter or Escape |
| Change hero (testing alone) | Right bumper | Q |

- **Wizard:** secondary conjures a box. Hold primary to move a box, and release to throw it.
- **Knight:** primary shoves boxes hard. Hold secondary to block with the shield.
- **Thief:** primary shoves boxes. The bow and the grappling hook are not built yet.

## How online play works

- Each player's PC moves its own hero and decides when that hero is hurt.
- The host's PC simulates the boxes and follows the Hardcore rules.
- While a wizard holds a box, that wizard's PC simulates it instead.

## Tests

The tests run bots against each other with fake lag, and check that every PC agrees about
where the boxes are.

```bash
GODOT=/path/to/godot tests/run.sh
```

## Folders

| Folder | Contents |
|---|---|
| `scenes/` | The menu, the test level, the heroes and the boxes |
| `scripts/` | Game code |
| `tests/` | Automated tests |
| `tools/` | The fake lag tool |
| `addons/godotsteam/` | The Steam plugin, version 4.24 |
