# Rummy, Shanghai and Ten Thousand: engine decisions

Where `rules.md` leaves a gap, the engine does the following.

## Turn flow

- Phases reported in `View.phase`: `draw`, `play`, `buy`, `hand_over`, `match_over`.
- `draw`: `DrawStock` or `DrawDiscard`. `play`: any number of `Meld` and `LayOff`, then `Discard`.
- The hand ends as soon as a hand is empty, with or without a final discard.
- The card taken from the discard pile cannot be discarded in the same turn, unless it is the only card left in the hand.

## Buying priority (Shanghai)

1. The player whose turn it is has first refusal. Taking the card with `DrawDiscard` closes the offer and nobody else is asked.
2. Choosing `DrawStock` refuses the card. The stock card is not dealt yet; the phase becomes `buy`.
3. The other players are asked one at a time, starting with the seat after the player whose turn it is, going round the table. `turn()` is the player who must answer `Buy` or `Decline`.
4. Skipped without being asked: players with no buys left, players who are already down, the player who discarded the card, and everyone when the stock and pile cannot cover the penalty.
5. The first `Buy` ends the asking. The buyer gets the discard and `buy_penalty` stock cards, then the waiting player receives a stock card and continues in `play`.

The first turned-up card of a deal can be bought too. Events come in this order: `Pass` for each decline, `Buy`, then `DrawStock` for the waiting player.

## Contract (Shanghai)

- Each `Meld` move lays one part. A set has 3 or more cards, a run has the contract length or more.
- A part is legal only when the cards left in the hand can still complete the rest, so a started contract can always be finished. Until it is finished only `Meld` is legal.
- Lay-offs are allowed in the same turn once the contract is complete. No further melds after that.
- Joker limit by meld length, sets and runs alike: 3-4 cards 1, 5-6 cards 2, 7-9 cards 3, 10 or more 4. It applies to lay-offs too.
- Spare jokers in a run go to the high end first. `Move.a = 1` on a `Meld` puts them at the low end.
- A joker laid off on a run goes to the high end when there is room. A second value `c[1]` selects the end: 0 low, 1 high.
- Two cards of the same rank and suit from different decks may share a set.

## Stock and blocked hands

- When the stock is empty the pile, except its top card, becomes the new stock: turned over in order in Rummy, shuffled in Shanghai or with `reshuffle = 1`.
- After two new stocks, a third exhaustion blocks the hand. It is also blocked when there is nothing to turn over, or after 400 turns.
- Blocked Rummy hand: the single lowest hand scores the difference to every other hand; a tie for lowest scores nothing. Blocked Shanghai hand: everybody scores what they hold.
- `HandEnd.a` is the winner or -1. `HandEnd.b` is 1 for a doubled going-rummy hand and 2 for a blocked hand.
- The double needs a turn that starts with no card of that player on the table, lay-offs included.
- A tie at or above the Rummy target plays another hand. A tie for lowest after the last Shanghai deal is a shared win.

## Ten Thousand

- Phases: `roll` (must roll), `keep` (must set dice aside), `choose` (roll, bank, or keep a different selection), `match_over`.
- Four or more of a kind scores the better of the table value and three of a kind plus singles, so four ones are 1100.
- `turn_points` is the whole turn including the current keep; `kept_points` is the current keep.
- `Roll.b` and `Keep.b` are bit masks of the dice positions. `Bust.a` is the points lost, `Bust.b` the penalty for three busts in a row.
- `Note` events with text `final_round` (player who reached the target) and `sudden_death` (a = bit mask of the tied players).
- `View.leader` is the player who started the final round, `View.contract` the target, `View.contract_text` is `final_round`, `sudden_death` or empty.
- With `three_farkles = 1` a third bust in a row costs 1000 points, and the score can go below zero.
