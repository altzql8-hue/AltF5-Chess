# AltF5 - Play Chess! Stockfish suite

Rayfield Gen2 chess assist for **Play Chess!** on Roblox. Built around a real Stockfish pipeline with a live, chess.com-style evaluation bar.

## Load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/altzql8-hue/AltF5-Chess/main/altf5.lua"))()
```

## What is inside

- **Real-time eval bar** - slim 18 px bar against the left edge of the board: warm charcoal for Black, white for White, green zero tick, floating score chip on the advantaged side. Every move is evaluated the same frame (local search streams depth by depth) and settles on Lichess cloud, ChessDB or stockfish.online at full depth. Mate fills the bar.
- **Auto Play** - time-aware move selection with strength, depth, blunder chance and cloud boost controls.
- **Fast Mode** - automatic Bullet / Blitz profiles that prefer instant cloud answers and fall back to a local alpha-beta search before the clock gets low.
- **Auto Hint** - the game's own hint arrow, configurable colour and opacity.
- **Auto Match** - queues your chosen pool time control (10+0, 3+2, 1+2), teleports, and reloads itself after the teleport from this repository (local `AltF5/main.luau` snapshot as fallback).
- **Customize / Settings** - persistent config in `AltF5/settings.json`.

## Notes

- Eval bar is shown from White's point of view. Positive = White better, negative = Black better; forced mate shows `M#`.
- Teleport reload fetches `altf5.lua` from this repo, so updates here reach an already-running install automatically.