class_name Games
extends RefCounted

const ORDER := ["blackbird", "spades", "hearts", "euchre", "rummy", "shanghai", "ten_thousand"]
const COVER_LAYER := {"blackbird": 0, "spades": 1, "hearts": 2, "euchre": 3, "rummy": 4, "shanghai": 5, "ten_thousand": 6}

const INFO := {
	"blackbird": {
		"title": "Blackbird", "line": "Bid for the nest, name the color, fear the bird", "players": [4], "teams": true,
		"options": [
			{"key": "ruleset", "label": "Deck", "values": [["41 cards", 0], ["45 cards, 1s high", 1], ["Full 57", 2]]},
			{"key": "target", "label": "Play to", "values": [["200", 200], ["300", 300], ["500", 500]], "default": 300}],
		"rules": [
			["The deck", "Four colors numbered up to 14, plus one Blackbird. The standard game leaves out 1 to 4. Fives are worth 5 points, tens and fourteens 10, and the Blackbird 20, for 120 points in all."],
			["Bidding", "You and the player across from you are partners. Bids start at 70 and rise in fives. Once you pass you are out. The highest bidder picks up the five-card nest, puts five cards back and names the trump color. If nobody bids, the dealer takes it for 70."],
			["Play", "The player left of the dealer leads. Follow the color that was led if you can. The Blackbird is the highest trump and may be played at any time."],
			["Scoring", "The side that takes the last trick also takes the points in the nest. Make your bid and you score everything you captured. Fall short and you lose the amount of the bid. The other side always keeps its points."]]},
	"spades": {
		"title": "Spades", "line": "Call your tricks, then take exactly that many", "players": [4], "teams": true,
		"options": [
			{"key": "target", "label": "Play to", "values": [["250", 250], ["500", 500], ["1000", 1000]], "default": 500},
			{"key": "bags", "label": "Bags", "values": [["On", 1], ["Off", 0]]},
			{"key": "blind_nil", "label": "Blind nil", "values": [["On", 1], ["Off", 0]]}],
		"rules": [
			["Bidding", "Everyone bids once, from nil to thirteen. Your bid and your partner's are added together."],
			["Play", "Follow suit if you can. Spades beat every other suit, but cannot be led until one has been played on another suit."],
			["Scoring", "Make your contract for ten points a trick, plus one for each extra trick, called a bag. Every ten bags costs 100. Miss the contract and you lose ten points for each trick bid."],
			["Nil", "Bid nil and take no tricks for 100 points, or lose 100 if you take any. When your side is 100 or more behind you can bid nil before seeing your cards, for 200."]]},
	"hearts": {
		"title": "Hearts", "line": "Take nothing, or take it all", "players": [4], "teams": false,
		"options": [
			{"key": "target", "label": "Play to", "values": [["50", 50], ["100", 100]], "default": 100},
			{"key": "moon", "label": "Shooting the moon", "values": [["Others +26", 0], ["You −26", 1]]},
			{"key": "jack_diamonds", "label": "Jack of diamonds −10", "values": [["Off", 0], ["On", 1]]}],
		"rules": [
			["Passing", "Before play, pass three cards: to the left, then right, then across. Every fourth hand nobody passes."],
			["Play", "The two of clubs leads. Follow suit if you can. Hearts cannot be led until one has been discarded, and no points may be played on the first trick."],
			["Scoring", "Each heart you take costs a point and the queen of spades costs thirteen. The game ends when somebody reaches the limit, and the lowest score wins."],
			["Shooting the moon", "Take every heart and the queen in one hand and everyone else gets 26 points instead."]]},
	"euchre": {
		"title": "Euchre", "line": "Five cards, two bowers, no mercy", "players": [4], "teams": true,
		"options": [
			{"key": "target", "label": "Play to", "values": [["5", 5], ["10", 10], ["15", 15]], "default": 10},
			{"key": "stick_dealer", "label": "Stick the dealer", "values": [["On", 1], ["Off", 0]]}],
		"rules": [
			["The deck", "Nines through aces, five cards each. In the trump suit the jack is highest, and the other jack of the same color becomes the second highest trump."],
			["Making trump", "One card is turned up. Each player may order it into the dealer's hand, making that suit trump, or pass. If everyone passes, each player may name another suit. With stick the dealer on, the dealer must choose."],
			["Going alone", "Whoever makes trump may play without a partner for a bigger reward."],
			["Scoring", "Three or four tricks score 1, all five score 2, and all five alone score 4. If the makers take fewer than three, the other side scores 2."]]},
	"rummy": {
		"title": "Rummy", "line": "Sets, runs and a well-timed exit", "players": [2, 3, 4], "teams": false,
		"options": [
			{"key": "target", "label": "Play to", "values": [["100", 100], ["200", 200], ["500", 500]], "default": 200},
			{"key": "rummy_bonus", "label": "Double for going rummy", "values": [["On", 1], ["Off", 0]]}],
		"rules": [
			["Your turn", "Draw from the stock or take the top discard. Lay down any melds you like, add cards to melds on the table, then discard one card."],
			["Melds", "Three or four cards of one rank, or three or more in a row in one suit. Aces are low."],
			["Scoring", "The first to run out of cards scores what everybody else still holds: face cards 10, aces 1, the rest their number. Going out in one turn with nothing on the table beforehand doubles it."]]},
	"shanghai": {
		"title": "Shanghai", "line": "Ten contracts, two decks, and a price for every card", "players": [3, 4, 5], "teams": false,
		"options": [
			{"key": "deals", "label": "Deals", "values": [["5", 5], ["7", 7], ["10", 10]], "default": 10},
			{"key": "buys", "label": "Buys per deal", "values": [["2", 2], ["3", 3], ["4", 4]], "default": 3}],
		"rules": [
			["Contracts", "Each deal asks for a different set of melds, from two sets in the first to three runs of five in the last. Lay the whole contract in one turn before anything else."],
			["Buying", "When the next player leaves the discard, anyone else may buy it along with one card from the stock. Buys are limited in each deal."],
			["Jokers and aces", "Jokers stand for any card, with a limit in each meld. Aces are high."],
			["After your contract", "Add cards to any meld on the table. The deal ends when somebody runs out."],
			["Scoring", "Cards left in your hand count against you: threes to nines 5, tens to kings 10, aces 15, twos 20, jokers 25. The lowest total wins."]]},
	"ten_thousand": {
		"title": "Ten Thousand", "line": "Six dice and the nerve to keep rolling", "players": [2, 3, 4], "teams": false,
		"options": [
			{"key": "target", "label": "Play to", "values": [["5,000", 5000], ["10,000", 10000]], "default": 10000},
			{"key": "opening", "label": "Points to get on the board", "values": [["None", 0], ["500", 500], ["1,000", 1000]], "default": 500}],
		"rules": [
			["Your turn", "Roll six dice and set aside at least one that scores. Bank your points, or roll the rest and risk them. If a roll scores nothing you lose the turn's points. Score with all six and you may roll them all again."],
			["Scoring dice", "Ones are 100 and fives are 50. Three of a kind is the number times 100, and three ones are 1,000. Four of a kind is 1,000, five is 2,000 and six is 3,000."],
			["Big rolls", "A straight, three pairs, or four of a kind with a pair is 1,500. Two triplets are 2,500."],
			["Winning", "When somebody banks 10,000, everyone else gets one last turn."]]},
}

const PEOPLE := [
	["Maren", 0.15], ["Otis", -0.25], ["Ines", 0.4], ["Caspian", 0.0], ["Wren", -0.1], ["Felix", 0.3], ["Odette", -0.3], ["Hollis", 0.1], ["Saoirse", 0.2], ["Bram", -0.15]]

const LEVELS := ["Easy", "Casual", "Expert", "Master"]


static func title(kind: String) -> String:
	return INFO[kind].title


static func defaults(kind: String) -> Dictionary:
	var out := {}
	for o in INFO[kind].options:
		out[o.key] = o.get("default", o.values[0][1])
	return out


static func layer(kind: String, id: int) -> int:
	return id if kind == "blackbird" else id % 54


static func suit(kind: String, id: int) -> int:
	if kind == "blackbird":
		return 4 if id == 56 else id / 14
	return 4 if id % 54 >= 52 else (id % 54) / 13


static func rank(kind: String, id: int) -> int:
	if kind == "blackbird":
		var n := id % 14 + 1
		return 30 if id == 56 else (15 if n == 1 else n)
	return 20 if id % 54 >= 52 else (id % 54) % 13 + 2


static func clocks() -> Array:
	return [["Off", 0], ["15 s", 15], ["30 s", 30], ["60 s", 60], ["90 s", 90], ["2 min", 120]]


static func has_trump(kind: String) -> bool:
	return kind in ["blackbird", "spades", "euchre"]


static func arrange(kind: String, ids: Array, trump: int, want: Dictionary) -> Array:
	if kind == "spades":
		trump = 3
	var down: bool = int(want.high_first) == 1
	var lead: bool = int(want.trump_first) == 1 and trump >= 0 and trump < 4
	var suits: Array = want.suits.map(func(s): return int(s))
	var keys := {}
	for id in ids:
		var s := suit(kind, id)
		var r := rank(kind, id)
		if kind == "rummy" and r == 14:
			r = 1
		if kind == "euchre" and trump >= 0 and r == 11 and s in [trump, 3 - trump]:
			r = 16 if s == trump else 15
			s = trump
		var place := suits.find(s) + 1
		if s == 4:
			place = -1 if down else 9
		elif lead and s == trump:
			place = 0
		keys[id] = [place, -r if down else r]
	var by_rank: bool = want.by == "rank"
	var out := ids.duplicate()
	out.sort_custom(func(a, b):
		var x: Array = keys[a]
		var y: Array = keys[b]
		if by_rank and lead and (x[0] == 0) != (y[0] == 0) and x[0] >= 0 and y[0] >= 0:
			return x[0] == 0
		var first := 1 if by_rank else 0
		if x[first] != y[first]:
			return x[first] < y[first]
		if x[1 - first] != y[1 - first]:
			return x[1 - first] < y[1 - first]
		return a < b)
	return out


static func suit_icon(kind: String, s: int) -> Texture2D:
	var names := ["berry", "leaf", "sun", "feather"] if kind == "blackbird" else ["clubs", "diamonds", "hearts", "spades"]
	return load("res://icons/%s.png" % names[s])


static func suit_name(kind: String, s: int) -> String:
	return (["Red", "Green", "Gold", "Blue"] if kind == "blackbird" else ["Clubs", "Diamonds", "Hearts", "Spades"])[s]


static func suit_color(kind: String, s: int) -> Color:
	if kind == "blackbird":
		return [Color("e0525c"), Color("4dbb8a"), Color("e2ab3c"), Color("6f9ee8")][s]
	return [Color("e9e3d6"), Color("ea5f66"), Color("ea5f66"), Color("e9e3d6")][s]
