/**************************************************************************/
/*  minigame_trace.h                                                      */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

#pragma once

// Compile-time startup tracer for the minigame templates.
//
// MINIGAME_STARTUP_TRACE=1 records lifecycle/stage events.
// MINIGAME_DEEP_TRACE=1 additionally records fine-grained shader and renderer events.
// Both default to 0 so release builds contain no executable trace path.

#ifndef MINIGAME_STARTUP_TRACE
#define MINIGAME_STARTUP_TRACE 0
#endif

#ifndef MINIGAME_DEEP_TRACE
#define MINIGAME_DEEP_TRACE 0
#endif

#define MINIGAME_TRACE_CONCAT_INNER(a, b) a##b
#define MINIGAME_TRACE_CONCAT(a, b) MINIGAME_TRACE_CONCAT_INNER(a, b)

#if MINIGAME_STARTUP_TRACE && defined(__EMSCRIPTEN__)

#include "core/string/print_string.h"
#include "core/string/ustring.h"

#include <emscripten/emscripten.h>

namespace MinigameTrace {

struct Event {
	const char *category = nullptr;
	const char *name = nullptr;
	double start_ms = 0.0;
	double end_ms = 0.0;
	int parent = -1;
	int arg = 0;
};

struct State {
	static constexpr int CAPACITY = 1024;
	static constexpr int MAX_DEPTH = 32;

	Event events[CAPACITY];
	int count = 0;
	int dropped = 0;
	int stack[MAX_DEPTH];
	int sp = 0;
	bool active = true;
	bool flushed = false;
};

inline State &state() {
	static State s;
	return s;
}

inline double now_ms() {
	return emscripten_get_now();
}

inline bool active() {
	const State &s = state();
	return s.active && !s.flushed;
}

inline int begin(const char *p_category, const char *p_name, int p_arg = 0) {
	State &s = state();
	if (!s.active || s.flushed) {
		return -1;
	}
	if (s.count >= State::CAPACITY) {
		s.dropped++;
		return -1;
	}
	const int idx = s.count++;
	Event &e = s.events[idx];
	e.category = p_category;
	e.name = p_name;
	e.start_ms = now_ms();
	e.end_ms = e.start_ms;
	e.parent = s.sp > 0 ? s.stack[s.sp - 1] : -1;
	e.arg = p_arg;
	if (s.sp < State::MAX_DEPTH) {
		s.stack[s.sp++] = idx;
	}
	return idx;
}

inline void end(int p_slot) {
	State &s = state();
	if (p_slot < 0 || p_slot >= s.count || s.flushed) {
		return;
	}
	Event &e = s.events[p_slot];
	if (e.end_ms <= e.start_ms) {
		e.end_ms = now_ms();
	}
	while (s.sp > 0 && s.stack[s.sp - 1] >= p_slot) {
		s.sp--;
	}
}

inline void point(const char *p_category, const char *p_name, int p_arg = 0) {
	State &s = state();
	if (!s.active || s.flushed) {
		return;
	}
	if (s.count >= State::CAPACITY) {
		s.dropped++;
		return;
	}
	Event &e = s.events[s.count++];
	e.category = p_category;
	e.name = p_name;
	const double t = now_ms();
	e.start_ms = t;
	e.end_ms = t;
	e.parent = s.sp > 0 ? s.stack[s.sp - 1] : -1;
	e.arg = p_arg;
}

struct Scope {
	int slot = -1;

	Scope(const char *p_category, const char *p_name, int p_arg = 0) {
		slot = begin(p_category, p_name, p_arg);
	}

	~Scope() {
		end(slot);
	}

	void finish() {
		end(slot);
		slot = -1;
	}
};

inline void flush() {
	State &s = state();
	if (s.flushed) {
		return;
	}
	const double flush_ms = now_ms();
	s.flushed = true;

	// Emitted as one JSON line so it can be captured from the console without
	// perturbing the startup path. Timestamps use the Emscripten monotonic clock
	// (the same time base as performance.now()).
	String out;
	out += "{\"format\":\"minigame-startup-trace\",\"version\":1,\"events\":[";
	for (int i = 0; i < s.count; i++) {
		const Event &e = s.events[i];
		if (i > 0) {
			out += ",";
		}
		const double end_ms = e.end_ms > 0.0 ? e.end_ms : flush_ms;
		out += "[\"";
		out += e.category;
		out += "\",\"";
		out += e.name;
		out += "\",";
		out += String::num(e.start_ms, 3);
		out += ",";
		out += String::num(end_ms, 3);
		out += ",";
		out += itos(e.arg);
		out += ",";
		out += itos(e.parent);
		out += "]";
	}
	out += "],\"dropped\":";
	out += itos(s.dropped);
	out += ",\"flush_ms\":";
	out += String::num(flush_ms, 3);
	out += "}";
	print_line(out);
}

} // namespace MinigameTrace

#define MINIGAME_TRACE_SCOPE(category, name) MinigameTrace::Scope MINIGAME_TRACE_CONCAT(mg_trace_scope_, __LINE__)(category, name)
#define MINIGAME_TRACE_SCOPE_ARG(category, name, arg) MinigameTrace::Scope MINIGAME_TRACE_CONCAT(mg_trace_scope_, __LINE__)(category, name, arg)
#define MINIGAME_TRACE_POINT(category, name) MinigameTrace::point(category, name)
#define MINIGAME_TRACE_POINT_ARG(category, name, arg) MinigameTrace::point(category, name, arg)
#define MINIGAME_TRACE_FLUSH() MinigameTrace::flush()
#define MINIGAME_TRACE_ACTIVE() MinigameTrace::active()

#if MINIGAME_DEEP_TRACE
#define MINIGAME_DEEP_SCOPE(category, name) MINIGAME_TRACE_SCOPE(category, name)
#define MINIGAME_DEEP_SCOPE_ARG(category, name, arg) MINIGAME_TRACE_SCOPE_ARG(category, name, arg)
#else
#define MINIGAME_DEEP_SCOPE(category, name) ((void)0)
#define MINIGAME_DEEP_SCOPE_ARG(category, name, arg) ((void)0)
#endif

#else // MINIGAME_STARTUP_TRACE

namespace MinigameTrace {

struct Scope {
	Scope(const char *, const char *, int = 0) {}
	void finish() {}
};

inline bool active() {
	return false;
}
inline void point(const char *, const char *, int = 0) {}
inline void flush() {}

} // namespace MinigameTrace

#define MINIGAME_TRACE_SCOPE(category, name) MinigameTrace::Scope MINIGAME_TRACE_CONCAT(mg_trace_scope_, __LINE__)(category, name)
#define MINIGAME_TRACE_SCOPE_ARG(category, name, arg) MinigameTrace::Scope MINIGAME_TRACE_CONCAT(mg_trace_scope_, __LINE__)(category, name, arg)
#define MINIGAME_TRACE_POINT(category, name) ((void)0)
#define MINIGAME_TRACE_POINT_ARG(category, name, arg) ((void)0)
#define MINIGAME_TRACE_FLUSH() ((void)0)
#define MINIGAME_TRACE_ACTIVE() false
#define MINIGAME_DEEP_SCOPE(category, name) ((void)0)
#define MINIGAME_DEEP_SCOPE_ARG(category, name, arg) ((void)0)

#endif // MINIGAME_STARTUP_TRACE
