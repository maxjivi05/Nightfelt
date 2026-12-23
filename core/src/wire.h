#pragma once
#include "game.h"

#include <type_traits>

namespace nf {

using Bytes = std::vector<uint8_t>;

class Writer {
public:
	static constexpr bool reading = false;
	Bytes out;

	template <class T>
	void io(const T &v) {
		static_assert(std::is_arithmetic_v<T> || std::is_enum_v<T>);
		const size_t at = out.size();
		out.resize(at + sizeof(T));
		std::memcpy(out.data() + at, &v, sizeof(T));
	}
	template <class T, size_t N>
	void io(const T (&v)[N]) {
		for (const T &x : v)
			io(x);
	}
	template <class T, class C>
	void list(const T *v, const C &n, int) {
		io(n);
		for (int i = 0; i < int(n); ++i)
			io(v[i]);
	}
};

class Reader {
public:
	static constexpr bool reading = true;
	const uint8_t *at;
	const uint8_t *end;
	bool ok = true;

	Reader(const uint8_t *data, size_t size) :
			at(data), end(data + size) {}

	template <class T>
	void io(T &v) {
		static_assert(std::is_arithmetic_v<T> || std::is_enum_v<T>);
		if (size_t(end - at) < sizeof(T)) {
			ok = false;
			return;
		}
		if constexpr (std::is_same_v<T, bool>) {
			ok = ok && *at <= 1;
			v = *at == 1;
		} else {
			std::memcpy(&v, at, sizeof(T));
		}
		at += sizeof(T);
	}
	template <class T, size_t N>
	void io(T (&v)[N]) {
		for (T &x : v)
			io(x);
	}
	template <class T, class C>
	void list(T *v, C &n, int limit) {
		io(n);
		if (int(n) < 0 || int(n) > limit) {
			ok = false;
			n = 0;
			return;
		}
		for (int i = 0; i < int(n); ++i)
			io(v[i]);
	}
	bool done() const { return ok && at == end; }
};

}
