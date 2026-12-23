# Nightfelt architecture

- `core/`: C++17 rules engine and bots, no engine dependency. Every game implements `nf::Game`.
- `extension/`: GDExtension binding that exposes `CardEngine` to Godot.
- `game/`: Godot 4.8 project (Mobile renderer, Vulkan and Metal).

## Core contract

- Card ids. Standard decks: `deck*54 + suit*13 + rank-2`, suits clubs 0, diamonds 1, hearts 2, spades 3; ranks 2 to 14 (ace); jokers `deck*54+52/53`. Blackbird: `colour*14 + number-1`, bird 56.
- `is_legal` is the full rule check for human input. `candidates` is a pruned list of sensible moves for search, never empty when `turn() >= 0`, and every candidate satisfies `is_legal`.
- `determinize(observer, rng)` replaces everything the observer cannot know with a random deal consistent with public information: known cards, shown voids, cards taken from the discard pile, hand sizes. It must not read hidden information to pick that deal.
- `log_likelihood` scores how well a sampled deal explains the bids and plays seen so far, given each player's profile.
- `utilities` is called at `hand_over()` and returns a value in 0..1 per player: an estimate of the chance to win the match from the resulting scores.
- `learn` runs once per finished hand on the real game and updates the saved profiles from what became public.
- Events are only recorded when `log` is set; clones used for search have `log == nullptr`.
