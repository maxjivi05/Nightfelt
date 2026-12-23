#pragma once
#include "game.h"

#include <atomic>

namespace nf {

struct SearchConfig {
	int threads = 2;
	double seconds = 0.6;
	int max_iterations = 60000;
	int deals = 96;
	double explore = 0.9;
	double softness = 0.0;
	double forget = 0.0;
	bool beliefs = true;
	bool shallow = false;
	uint64_t seed = 1;
	const std::atomic<bool> *stop = nullptr;
};

struct SearchStats {
	struct Line {
		Move move;
		int visits = 0;
		double value = 0;
	};
	std::vector<Line> lines;
	int iterations = 0;
	double seconds = 0;
	double effective_deals = 0;
};

Move choose_move(const Game &game, const Profiles &profiles, const SearchConfig &config, SearchStats *stats = nullptr);

SearchConfig difficulty_config(int level);

}
