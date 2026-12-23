# Card/dice game rules spec (implementable defaults)

Sources fetched: pagat.com (Kentucky Rook kt5/rook.html, spades, hearts, euchre, rummy, ctrummy), Hasbro Rook instruction sheet PDF (2011, 021040000 / B0966; https://cdn.shopify.com/s/files/1/1144/4282/files/Rook_Card_Game_Instructions_PDF.pdf), Hasbro page https://instructions.hasbro.com/en-us/instruction/rook-card-game (summary only), rummyrulebook.com/pages/contract-shanghai, dongood.github.io/games/card/shanghai.html, en.wikipedia.org Shanghai_rum and Farkle. Rules paraphrased. Items marked [unverified] come from general knowledge, not a fetched page. Bicyclecards.com was not fetched.

---
## 1. Rook (4-player partnership; seats N/S vs E/W; dealer rotates left)

Source of truth for default: Hasbro 2011 sheet. Pagat Kentucky Rook/Kentucky Discard: https://www.pagat.com/kt5/rook.html

### Deck variants (expose as "Rook ruleset")
| Ruleset | Cards | Removed | Counters | Total | Deal | Min bid | Target |
|---|---|---|---|---|---|---|---|
| **Hasbro / Kentucky Discard (DEFAULT)** | 41 | all 1,2,3,4 (+Bird added) | 5=5, 10=10, 14=10, Bird=20 | 120 | 9 each + 5 nest | 70 | 300 |
| Kentucky Rook (pagat main) | 45 | 2,3,4 | 1=15, 5=5, 10=10, 14=10, Bird=20 | 180 | 10 each + 5 nest | 100 | 500 |
| Call Partner (pagat, 57 cards) | 57 | none | as Kentucky Rook, +20 last trick | 200 | 13 each + 5 nest | any x5 | 500 per player |

Conflict: pagat says "Kentucky Discard" is a 41-card, 120-point game with 9-card hands, bid min 70 and target 300 (matches Hasbro). Pagat's 1s-high, 15-point version is the 45-card Kentucky Rook (max 180), where 2-4 are out and 1s are in. Hasbro's sheet has no 1s at all. Recommend: default Hasbro 41-card; offer 45-card and 57-card as options. Current Hasbro 100th-anniversary sheet not text-verified [unverified; assume same as 2011].

### Default (Hasbro) rules
- Ranks high to low in every colour: 14,13,12,11,10,9,8,7,6,5. Four colours (green, red, black, yellow). Bird = card 41.
- Deal: shuffle, cut; deal one card at a time clockwise, setting one card face down to the nest after each full round until the nest holds 5, then continue. 9 cards each. Player left of previous dealer deals next hand.
- Misdeal: any card of rank 10 or higher exposed in the deal means a mandatory redeal by the same dealer. Any lower exposed card lets any player demand a redeal (same dealer).
- Bidding: starts left of dealer, clockwise. Opening bid at least 70; each raise at least +5; all bids multiples of 5; maximum 120 (total counters). A pass is final for the hand. Ends when no one raises. Hasbro says nothing about all-pass: default dealer forced to take it at 70 [pagat's rule for Kentucky Rook, adapted].
- Nest: bidder takes 5 nest cards (hand = 14), discards any 5 face down (counters may be buried), then names trump colour. Wrong discard count = 40-point penalty to that side.
- Lead: player left of dealer leads the first trick (not the bidder). Winner of each trick leads next.
- Follow suit: must follow led colour if able. Cannot follow: may play any card (trump, bird, or throwaway).
- Bird: highest trump regardless of the named colour ("trumps trump"). May be played at any time, even if the player can follow suit or has trump. If the Bird is led, others must play a trump if they have one. If trump is led and a player has no other trump, they must play the Bird. Bird wins any trick it is in.
- Trick winner: Bird, else highest trump, else highest of led colour.
- Last trick: winner captures the nest and its counters.
- Scoring: each side totals counters won (plus nest for the last-trick side). Bidding side makes it if total >= bid: scores all its counters (including overage). If short ("set"): scores nothing for counters and subtracts the full bid from its running score (can go negative). The defending side always scores its counters.
- Penalties: table talk suggesting partner's play = -40. Renege (not following when able): fixable before next trick is taken; otherwise the hand ends, offender's side set by the bid amount (even if defenders), other side scores counters it won so far.
- Game end: first side to 300. If both reach 300 on the same hand, higher total wins; exact tie = play another hand.
- Options: target 500; bid cap; 45-card / 57-card deck (57-card: Bird ranks between 11 and 10 in the trump suit per pagat Call Partner, and does not trump everything; use Hasbro "highest trump" in Hasbro mode); fixed number of hands; no-nest beginner game (Hasbro: trump = first nest card, counters 1/2/2/4, first to 40).
- Edge cases: Bird cannot be buried? Hasbro silent; default allow only counters to be buried but Bird may be buried [pagat Kentucky Discard lets count cards go in nest; unverified for Bird] -> recommend forbid burying the Bird.

---
## 2. Spades (4 players, 2 fixed partnerships, 52 cards, 13 each)
Source: https://www.pagat.com/boston/spades.html
- Deal 13 each; spades always trump; ranks A high to 2.
- Bidding: once each, starting left of dealer, no pass, 0-13 per player (0 = Nil). Team contract = sum of the two bids.
- Play: first lead by player left of dealer, any non-spade (unless only spades). Spades cannot be led until broken (a spade was played on a non-spade trick) or the leader holds only spades. Must follow suit; may trump when void.
- Scoring made contract: 10 x contract tricks + 1 per overtrick (bag). Failed: -10 x contract. Nil: +100 made, -100 failed (bidder's tricks then count as bags for the side, not toward partner's contract). Blind Nil (bid before looking, partner passes? default: 2-card exchange per pagat): +200/-200; allowed only when side trails by >= 100 (option, default on).
- Bags: every 10 accumulated bags = -100 and bag counter reduces by 10.
- Game end: first side to 500. If both pass on the same deal, higher score wins; tie = play another deal. Options: 300 or 1000 target; losing at -200 [unverified]; no Blind Nil; Double Nil.
- Edge: team where one bids Nil still scores partner's bid normally.

---
## 3. Hearts (4 players, 52 cards, 13 each)
Source: https://www.pagat.com/reverse/hearts.html
- Passing: 3 cards, hand 1 left, 2 right, 3 across, 4 hold; repeat. Pass simultaneous and face down.
- Lead: holder of 2 of clubs leads it. Must follow suit.
- First trick: default no penalty cards (any heart or Q of spades) on trick 1 unless hand holds nothing else (pagat lists as variant; "wide open" option).
- Hearts cannot be led until broken (a heart played earlier), unless leader has only hearts. Default: Q of spades does not break hearts (option on).
- Scoring: each heart 1, Q of spades 13, total 26 per hand.
- Shoot the moon (one player takes all 26): default other three players +26 each, shooter 0. Option: shooter -26 instead, or player chooses (if shooter would not exceed 100 ... [unverified]).
- Game ends when someone reaches >= 100 at end of hand; lowest score wins. Tie for lowest: play extra hands until clear (pagat variant). Option: Jack of diamonds = -10.

---
## 4. Euchre (4 players, 2 partnerships, 24 cards: 9-A)
Source: https://www.pagat.com/euchre/euchre.html (page gives UK scoring; NA scoring below is standard, [unverified] from general knowledge)
- Deal 5 each (3-2 or 2-3), turn up next card; rest stock.
- Bower ranking in trump: right bower (jack of trump), left bower (other jack of same colour; counts as trump suit, not its printed suit), A,K,Q,10,9. Non-trump A high to 9.
- Round 1: starting left of dealer, each may order up (up-card suit trump; dealer picks it up and discards one) or pass. USA: dealer's partner may order it up (they play with dealer).
- Round 2 (all passed): up-card turned down; each in turn names any other suit or passes. Default stick the dealer ON: if all pass to dealer, dealer must name. If off, everyone passing = redeal (next dealer).
- Going alone: maker (and option: either side) declares alone with the call; partner sits out. Lone defenders allowed (option).
- Play: left of dealer leads (if that player sits out, next player). Follow suit (left bower follows trump). Highest trump or highest of lead suit wins; winner leads.
- Scoring: makers 3 or 4 tricks = 1 point; all 5 (march) = 2; alone and all 5 = 4; alone 3-4 tricks = 1; euchred (makers <3) = defenders 2. Game to 10; ties impossible except simultaneous reached (makers' score counts first - default: the team that played the hand wins).
- Misdeal: wrong card count/exposed card = redeal same dealer [unverified]. Options: first to 5/7; 4-point lone march; no stick the dealer.

---
## 5. Rummy (basic/straight, 2-4 players; support up to 6)
Source: https://www.pagat.com/rummy/rummy.html
- One 52-card deck. Deal: 2 players 10 cards, 3-4 players 7, 5-6 players 6. Turn up first discard.
- Melds: set 3-4 of a rank; run 3+ consecutive same suit; ace low only (A-2-3 ok, Q-K-A not).
- Turn: draw top of stock or top discard; may lay down melds and lay off to any meld on table (cannot rearrange); discard one card. Cannot discard the same card taken from discard on that turn.
- Going out: empty hand by meld/lay off/discard; play ends at once. Going out with no discard allowed.
- Going rummy: player who has made no meld and goes out in one turn scores double (option, default on).
- Stock exhaustion: turn over discards (no shuffle) to form new stock (pagat default). Options: shuffle, block rummy ends hand.
- Card values: K,Q,J 10; A 1; others face value. Winner of the hand scores total of all opponents' remaining cards. Default target 100 (pagat: pre-agreed; this default is a recommendation). Highest total at target wins; tie: play another hand. Option: pile rummy (take several discards).

---
## 6. Shanghai Rum (3-5 players, 10 deals) — one consistent default
Sources: https://rummyrulebook.com/pages/contract-shanghai ; https://en.wikipedia.org/wiki/Shanghai_rum ; https://dongood.github.io/games/card/shanghai.html ; https://www.pagat.com/rummy/ctrummy.html
Sources disagree widely (7-round vs 10-round, hand size, joker limits, scoring); defaults below picked for consistency.
- Decks: 3-4 players: two 54-card decks (4 jokers). 5 players: three decks (6 jokers). 2s are NOT wild.
- Deal 11 cards each every deal. Turn up one discard. Contracts of 13+ cards need buys to be achievable.
- Contracts (set = 3 same rank; run = consecutive same suit, 4+ as stated):
 1 two sets; 2 one set + one run of 4; 3 two runs of 4; 4 three sets; 5 one set + run of 7; 6 two sets + run of 5; 7 three runs of 4; 8 one set + run of 10; 9 three sets + run of 5; 10 three runs of 5 (no extra discard on last-card melds if hand empty).
- Aces high only (Wikipedia); a run may not wrap; ten-run is 5..A or lower.
- Melding: must lay the full contract in one turn, only once per deal, on your own turn. Extra cards beyond contract may then be laid off that same turn.
- Lay-offs: only after you have melded (same turn OK); to any player's meld; runs must remain sequences. Conflict: pagat Contract Rummy requires an earlier turn; recommend same-turn allowed (matches rummyrulebook and dongood).
- Buying: any player (not the one about to draw) may claim the top discard before the next player draws; they also take 1 penalty card from the stock (conflict: Wikipedia says 2). Priority: nearest after the player to draw. Limit 3 buys per player in deals 1-8, 4 in deals 9-10. Only one buyer per discard.
- Jokers: stand for any missing card; limit per meld: set of 3: 1; run of 4: 1; run of 5: 2; run of 7: 3; run of 10: 4 (rummyrulebook), and never more jokers than natural cards. Jokers in sets keep their assigned suit rank. Option: replace a meld joker with the natural card (+ must lay off the joker same turn).
- Scoring (cards left in hand): 3-9 = 5, 10-K = 10, A = 15, 2 = 20, joker = 25 (Wikipedia). Going out = 0. Lowest total after 10 deals wins; tie: shared win or extra deal [no source]. Option: go-out bonus.

---
## 7. Farkle (2+ players, 6 dice; Wikipedia https://en.wikipedia.org/wiki/Farkle , other tables vary)
Scoring, default (only scoring dice on a roll count; combos must come from one roll):
- Single 1 = 100; single 5 = 50.
- Three of a kind: 1s = 1000, 2s = 200, 3s = 300, 4s = 400, 5s = 500, 6s = 600.
- Four of a kind = 1000; five = 2000; six = 3000 (sources vary: add/double; Wikipedia says scored by adding, doubling or set values).
- Straight (1-6) = 1500. Three pairs = 1500 (source variants 750/1000/2000). Two triplets = 2500. Four of a kind + a pair = 1500. Six dice no score = 500 (option).
- Turn: roll all six; set aside >=1 scoring die; may bank or roll the rest. No scoring dice = Farkle: lose turn points. Hot dice: when all six have scored, roll all six again, no limit (option: mandatory).
- Opening threshold: must score >= 500 in a single turn to bank the first time (variants 300/350 per turn, 1000).
- End: when a player reaches >= 10,000 at bank, each other player gets one final turn; highest total wins. Tie: sudden-death round. Option: three consecutive Farkles = -1000 [unverified common house rule]; exact 10,000 "welfare" option.
