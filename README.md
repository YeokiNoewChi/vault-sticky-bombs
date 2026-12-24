# Vault Breach

A single-player mod for GTA VI (game build 1.0.2.1) that lets you blow a bank vault door open.
One press at the door and your character walks in, takes two shaped charges out of a duffel bag
and plants them on the door by hand. Step back, detonate, and the door swings open.

| Planting | Charge on the door | Detonation |
|---|---|---|
| ![She takes a charge from the bag at the vault door](docs/plant.jpg) | ![A shaped charge planted on the vault door](docs/charge.jpg) | ![The charges going off](docs/blast.jpg) |

## What it does

- Walk towards a locked vault door with sticky bombs in your inventory (two for a full plant). From about
  4 m away the game's own interaction prompt shows **PLANT EXPLOSIVE**.
- Press it once. Your character walks up to the door, a duffel bag goes on her back, and she
  plants two shaped charges, one high and one low, with the charge-planting move from the cargo
  ship job. Each charge costs one sticky bomb; with only one left she plants one.
- A help box tells you how to set them off: the normal detonate button from anywhere, or the
  **DETONATE CHARGES** prompt that shows next to the charges while you can see them. Pressed
  close by, the prompt gives you a 2 second fuse to get back.
- Two blasts at the door unlock it and swing it open.
- The bag stays on your back for good, as your stash bag, so the money you grab goes straight
  into it. If you already carry a bag, the mod leaves it alone and does not add its own.

Sticky bombs you plant by hand or throw at the door still count: any two blasts within 5 m of
the door open it.

> **No VISE? There is a separate version for [ViceHook](https://github.com/0x000NULL/vicehook).** Get it from
> [its own release](https://github.com/YeokiNoewChi/vault-sticky-bombs/releases/tag/v2.5.0-vicehook), not from
> the latest one. Its files and steps are in [`vicehook/`](vicehook). Everything below is for VISE.

## Requirements

- Game build **1.0.2.1**, single-player.
- [VISE](https://github.com/letilav0/VISE) script extender, with its
  `scripts/lib/prompt_helpers.luau` and `scripts/lib/game_ui.luau` libraries in place (they ship
  with VISE). **Latest version it works with: 0.9.8** (checked in the game on 2026-12-23 with a pretend
  door: the walk, both charges, the bag and the blast; a real vault was opened on 0.6.2). It was made
  with 0.6.2, which still works.

## Install

1. Copy `vault_sticky.luau` and the `vault_sticky` folder (three short sounds) into VISE's
   `scripts` folder, side by side.
2. Start the game. The script loads once you are past the menu.

Messages go to `vise.log` with the tag `[vault-sticky]`.

## Settings

At the top of `vault_sticky.luau`:

| Setting | Default | Meaning |
|---|---|---|
| `CFG.blasts_needed` | 2 | blasts it takes to open the door |
| `CFG.blast_radius` | 5.0 | metres from the door within which a bomb or blast counts |
| `PLANT.enabled` | true | set to false to drop the prompt and only keep "blasts open the door" |
| `PLANT.close` | 4.0 | metres from the door's face at which the prompt is offered |
| `PLANT.glory` | true | set to false for the older plant, which puts real sticky bombs on the door |

## Known limits

- The charges go on in front of where your character stands. On some doors that puts one close
  to the handle or the dials.
- Pressed right at the door (closer than about a metre), your character can twitch for a moment
  before she takes out the first charge. Press from a few steps back for a clean start.
- If the charge-planting move cannot load, the mod falls back to planting real sticky bombs.
- The vault alarm still goes off.
- Made and checked with a PlayStation-style pad. Keyboard and other pads have not been checked.
- Other game builds are not supported.

## Credits

- Made by Theos Hachi.
- [VISE](https://github.com/letilav0/VISE) (MIT) for the script extender and its prompt and
  game UI helpers.
- The two vault door model hashes are facts published by the OpenVault project. No code of
  theirs is used.
- Native call forms were read from scripts decompiled with OpenRage.
- The three sounds in `vault_sticky` were made for this mod.

This mod contains no game files and no code from the game. It is not affiliated with or endorsed
by Rockstar Games or Take-Two Interactive.

## Licence

MIT, see `LICENSE`.
