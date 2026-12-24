# Vault Breach for ViceHook

The [Vault Breach](https://github.com/YeokiNoewChi/vault-sticky-bombs) mod for people who use
[ViceHook](https://github.com/0x000NULL/vicehook) and not VISE. If you use VISE, take the
[main release](https://github.com/YeokiNoewChi/vault-sticky-bombs/releases/latest) instead.

## You need

- Game build **1.0.2.1**, single-player.
- **ViceHook 0.31.0** or newer, with its `ViceLuau.asi`, and `ViceMenu.asi` or `ViceLua.asi`. Its
  `install.bat` puts them in.

The three short sounds are the same as in the main version (`../vault_sticky`); the release zip has everything in place.

## Install

Close the game. Copy everything from this zip's `scripts` folder into the `scripts` folder inside the
mods folder ViceHook uses (the one with `ViceHook.dll`):

```text
scripts\vault_sticky.luau
scripts\vault_sticky\            three short sounds
scripts\vault_breach_objects\    a small Lua mod that makes the bag and the charges
```

All three are needed. Without `vault_breach_objects` the character walks up but nothing is planted.

## What is different from the VISE version

- The **PLANT EXPLOSIVE** and **DETONATE CHARGES** prompts are ViceHook's: **A** on an Xbox pad, cross on a
  PlayStation pad, **E** on the keyboard. They show at the bottom right of the screen, not on the door.
- Everything else is the same script.

## Tested

On 2026-12-23 with ViceHook 0.31.0, in the game, at a vault door placed in the open: the PLANT EXPLOSIVE prompt,
the walk, the bag, both charges, the DETONATE CHARGES prompt and the blast, with the button presses sent by a test script. **Not
seen on ViceHook yet:** the door swinging open, because a placed door cannot open. In a bank it uses the same
steps as the VISE version, which has opened a real vault.

Messages go to `ViceHook.log`, with the tag `[vault-sticky]`.

MIT, see `LICENSE`. No ViceHook files are included.
