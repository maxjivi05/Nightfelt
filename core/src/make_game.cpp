#include "dice.h"
#include "rummy.h"
#include "trick_game.h"

namespace nf {

std::unique_ptr<Game> make_game(const std::string &kind, int players, const Options &options) {
	if (kind == "blackbird")
		return std::make_unique<TrickGame>(Kind::Blackbird, options);
	if (kind == "spades")
		return std::make_unique<TrickGame>(Kind::Spades, options);
	if (kind == "hearts")
		return std::make_unique<TrickGame>(Kind::Hearts, options);
	if (kind == "euchre")
		return std::make_unique<TrickGame>(Kind::Euchre, options);
	if (kind == "rummy")
		return std::make_unique<RummyGame>(false, players, options);
	if (kind == "shanghai")
		return std::make_unique<RummyGame>(true, players, options);
	if (kind == "ten_thousand")
		return std::make_unique<DiceGame>(players, options);
	return nullptr;
}

}
