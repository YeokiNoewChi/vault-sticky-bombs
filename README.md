# Vault Sticky Bombs

A single-player mod for GTA VI (game build 1.0.2.1) that lets you blow a bank vault door open
with sticky bombs, using the game's own prompt and the game's own plant move.

## What it does

- Walk up to a locked vault door with sticky bombs in your inventory. The game's own
  interaction prompt shows **PLANT STICKY BOMB**.
- Press it and your character plants a bomb on the door by hand (the same L2 + circle move you
  would do yourself next to a wall).
- Press it again for the second bomb. The game will not plant twice in one spot, so the second
  one goes on in the other stance: if you stood for the first, you crouch for the second, and
  the other way round. Afterwards you are put back in the stance you started in, and the weapon
  you were holding comes back to your hand.
- Once two bombs are on or near the door, the prompt goes away.
- Detonate with the game's normal detonate button. Two blasts at the door unlock it and swing
  it open.

Bombs are counted from the real bombs in the world, not from prompt presses. You can plant by
hand, throw them at the door or the frame, walk off mid-way and come back: whatever lies within
5 m of the door counts.

## Requirements

- Game build **1.0.2.1**, single-player.
- [VISE](https://github.com/letilav0/VISE) script extender (made with version 0.6.2), with its
  `scripts/lib/prompt_helpers.luau` library in place (it ships with VISE).

## Install

1. Copy `vault_sticky.luau` into VISE's `scripts` folder.
2. Start the game. The script loads once you are past the menu.

Messages go to `vise.log` with the tag `[vault-sticky]`.

## Settings

At the top of `vault_sticky.luau`:

| Setting | Default | Meaning |
|---|---|---|
| `blasts_needed` | 2 | bombs it takes to open the door |
| `blast_radius` | 5.0 | metres from the door within which a bomb or blast counts |
| `PLANT.enabled` | true | set to false to drop the prompt and only keep "blasts open the door" |
| `PLANT.close` | 1.0 | how close to the door's face the prompt is offered |

## Known limits

- The game only hand-plants when you stand right at a flat part of the door. If a plant does not
  happen within a few seconds the mod changes stance and tries once more; if that fails too, step
  a little to the side and press again.
- The vault alarm still goes off.
- Made and checked with a PlayStation-style pad. The plant uses the game's own controls, so other
  pads and the keyboard should behave the same, but that has not been checked.
- Other game builds are not supported.

## Credits

- Made by Theos Hachi.
- [VISE](https://github.com/letilav0/VISE) (MIT) for the script extender and the prompt helper.
- The two vault door model hashes are facts published by the OpenVault project. No code of
  theirs is used.
- Native call forms were read from scripts decompiled with OpenRage.

This mod contains no game files and no code from the game. It is not affiliated with or endorsed
by Rockstar Games or Take-Two Interactive.

## Licence

MIT, see `LICENSE`.
