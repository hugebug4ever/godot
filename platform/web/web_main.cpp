/**************************************************************************/
/*  web_main.cpp                                                          */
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

#include "display_server_web.h"
#include "godot_js.h"
#include "os_web.h"

#include "core/config/engine.h"
#include "core/io/resource_loader.h"
#include "core/minigame_startup.h"
#include "core/minigame_trace.h"
#include "core/os/main_loop.h"
#include "core/os/os.h"
#include "core/profiling/profiling.h"
#include "main/main.h"

#ifdef TOOLS_ENABLED
#include "core/io/file_access.h"
#include "editor/web_tools_editor_plugin.h"
#include "scene/main/scene_tree.h"
#include "scene/main/window.h" // SceneTree only forward declares it.
#endif

#include <emscripten/emscripten.h>

#include <cstdlib>

static OS_Web *os = nullptr;
#ifndef PROXY_TO_PTHREAD_ENABLED
static uint64_t target_ticks = 0;
#endif

static bool main_started = false;
static bool shutdown_complete = false;
static bool first_main_iteration_traced = false;

enum MinigameStartupStatus {
	MINIGAME_STARTUP_IDLE = 0,
	MINIGAME_STARTUP_RUNNING = 1,
	MINIGAME_STARTUP_DONE = 2,
	MINIGAME_STARTUP_CANCELLED = 3,
	MINIGAME_STARTUP_ERROR = 4,
};

enum MinigameStartupStage {
	MINIGAME_STAGE_NONE = -1,
	MINIGAME_STAGE_SETUP2_PRE_RENDER = 0,
	MINIGAME_STAGE_RENDER_BEGIN,
	MINIGAME_STAGE_RENDER_VARIANTS,
	MINIGAME_STAGE_RENDER_FINISH,
	MINIGAME_STAGE_SERVICES,
	MINIGAME_STAGE_SCENE_TYPES,
	MINIGAME_STAGE_SCENE_MODULES,
	MINIGAME_STAGE_FINALIZE,
	MINIGAME_STAGE_MAIN_START,
};

static int startup_status = MINIGAME_STARTUP_IDLE;
static int startup_stage = MINIGAME_STAGE_NONE;
static bool startup_cancel_requested = false;
static bool startup_abi_ready = false;
static bool startup_dispose_scheduled = false;

void print_web_header();

static void flush_startup_trace_once() {
	MINIGAME_TRACE_FLUSH();
}

void exit_callback() {
	flush_startup_trace_once();
	if (!shutdown_complete) {
		return; // Still waiting.
	}
	if (main_started) {
		Main::cleanup();
		main_started = false;
	}
	int exit_code = OS_Web::get_singleton()->get_exit_code();
	delete os; // We used a normal new, so it needs a normal delete.
	os = nullptr;
	godot_cleanup_profiler();
	emscripten_force_exit(exit_code); // Exit runtime.
}

void cleanup_after_sync() {
	shutdown_complete = true;
}

static void schedule_runtime_dispose() {
	if (!os || startup_dispose_scheduled) {
		return;
	}
	startup_dispose_scheduled = true;
	emscripten_cancel_main_loop();
	emscripten_set_main_loop(exit_callback, -1, false);
	godot_js_os_finish_async(cleanup_after_sync);
}

void main_loop_callback() {
#ifndef PROXY_TO_PTHREAD_ENABLED
	uint64_t current_ticks = os->get_ticks_usec();
#endif

	bool force_draw = DisplayServerWeb::get_singleton()->check_size_force_redraw();
	if (force_draw) {
		Main::force_redraw();
#ifndef PROXY_TO_PTHREAD_ENABLED
	} else if (current_ticks < target_ticks) {
		return; // Skip frame.
#endif
	}

#ifndef PROXY_TO_PTHREAD_ENABLED
	int max_fps = Engine::get_singleton()->get_max_fps();
	if (max_fps > 0) {
		if (current_ticks - target_ticks > 1000000) {
			// When the window loses focus, we stop getting updates and accumulate delay.
			// For this reason, if the difference is too big, we reset target ticks to the current ticks.
			target_ticks = current_ticks;
		}
		target_ticks += (uint64_t)(1000000 / max_fps);
	}
#endif

	const bool exit_requested = os->main_loop_iterate();
	if (!first_main_iteration_traced) {
		first_main_iteration_traced = true;
		MINIGAME_TRACE_POINT("lifecycle", "first_main_iteration");
	}
	flush_startup_trace_once();
	if (exit_requested) {
		emscripten_cancel_main_loop(); // Cancel current loop and set the cleanup one.
		emscripten_set_main_loop(exit_callback, -1, false);
		godot_js_os_finish_async(cleanup_after_sync);
	}
}

static void start_game_main_loop(bool p_run_first_iteration) {
	print_web_header();

	main_started = true;

	// Ease up compatibility.
	ResourceLoader::set_abort_on_missing_resources(false);

	int ret = Main::start();
	os->set_exit_code(ret);
	os->get_main_loop()->initialize();
#ifdef TOOLS_ENABLED
	if (Engine::get_singleton()->is_project_manager_hint() && FileAccess::exists("/tmp/preload.zip")) {
		PackedStringArray ps;
		ps.push_back("/tmp/preload.zip");
		SceneTree::get_singleton()->get_root()->emit_signal(SNAME("files_dropped"), ps);
	}
#endif
	emscripten_set_main_loop(main_loop_callback, -1, false);
	startup_status = MINIGAME_STARTUP_DONE;
	MINIGAME_TRACE_POINT("lifecycle", "startup_done");
	if (p_run_first_iteration) {
		// We are inside an animation frame, we want to immediately draw on the newly setup canvas.
		main_loop_callback();
	}
}

static void stop_staged_startup(int p_status) {
	startup_status = p_status;
	emscripten_cancel_main_loop();
	MINIGAME_TRACE_POINT_ARG("lifecycle", p_status == MINIGAME_STARTUP_CANCELLED ? "startup_cancelled" : "startup_failed", startup_stage);
	flush_startup_trace_once();
}

static void startup_loop_callback() {
	if (startup_cancel_requested) {
		stop_staged_startup(MINIGAME_STARTUP_CANCELLED);
		return;
	}

	MINIGAME_TRACE_SCOPE_ARG("startup", "step", startup_stage);

	switch (startup_stage) {
		case MINIGAME_STAGE_SETUP2_PRE_RENDER: {
			const Error err = Main::setup2_stage_pre_render();
			if (err != OK) {
				stop_staged_startup(MINIGAME_STARTUP_ERROR);
				return;
			}
			startup_stage = MINIGAME_STAGE_RENDER_BEGIN;
		} break;
		case MINIGAME_STAGE_RENDER_BEGIN: {
			const Error err = Main::setup2_stage_render_begin(true);
			if (err != OK) {
				stop_staged_startup(MINIGAME_STARTUP_ERROR);
				return;
			}
			startup_stage = MINIGAME_STAGE_RENDER_VARIANTS;
		} break;
		case MINIGAME_STAGE_RENDER_VARIANTS: {
			if (!Main::setup2_stage_render_step()) {
				// A single glLinkProgram cannot be interrupted. Yield after
				// this variant so the next one starts in a later frame.
				MINIGAME_TRACE_POINT_ARG("startup", "yield", startup_stage);
				return;
			}
			startup_stage = MINIGAME_STAGE_RENDER_FINISH;
		} break;
		case MINIGAME_STAGE_RENDER_FINISH: {
			Main::setup2_stage_render_finish();
			startup_stage = MINIGAME_STAGE_SERVICES;
		} break;
		case MINIGAME_STAGE_SERVICES: {
			const Error err = Main::setup2_stage_services(true);
			if (err != OK) {
				stop_staged_startup(MINIGAME_STARTUP_ERROR);
				return;
			}
			startup_stage = MINIGAME_STAGE_SCENE_TYPES;
		} break;
		case MINIGAME_STAGE_SCENE_TYPES: {
			const Error err = Main::setup2_stage_scene_types();
			if (err != OK) {
				stop_staged_startup(MINIGAME_STARTUP_ERROR);
				return;
			}
			startup_stage = MINIGAME_STAGE_SCENE_MODULES;
		} break;
		case MINIGAME_STAGE_SCENE_MODULES: {
			const Error err = Main::setup2_stage_scene_modules();
			if (err != OK) {
				stop_staged_startup(MINIGAME_STARTUP_ERROR);
				return;
			}
			startup_stage = MINIGAME_STAGE_FINALIZE;
		} break;
		case MINIGAME_STAGE_FINALIZE: {
			const Error err = Main::setup2_stage_finalize();
			if (err != OK) {
				stop_staged_startup(MINIGAME_STARTUP_ERROR);
				return;
			}
			startup_stage = MINIGAME_STAGE_MAIN_START;
		} break;
		case MINIGAME_STAGE_MAIN_START: {
			if (startup_cancel_requested) {
				stop_staged_startup(MINIGAME_STARTUP_CANCELLED);
				return;
			}
			emscripten_cancel_main_loop();
			start_game_main_loop(false);
			return;
		}
		default:
			stop_staged_startup(MINIGAME_STARTUP_ERROR);
			return;
	}

	MINIGAME_TRACE_POINT_ARG("startup", "yield", startup_stage);
}

void print_web_header() {
	// Emscripten.
	char *emscripten_version_char = godot_js_emscripten_get_version();
	String emscripten_version = vformat("Emscripten %s", emscripten_version_char);
	// `free()` is used here because it's not memory that was allocated by Godot.
	free(emscripten_version_char);

	// Build features.
	String thread_support = OS::get_singleton()->has_feature("threads")
			? "multi-threaded"
			: "single-threaded";
	String extensions_support = OS::get_singleton()->has_feature("web_extensions")
			? "GDExtension support"
			: "no GDExtension support";

	Vector<String> build_configuration = { emscripten_version, thread_support, extensions_support };
	print_line(vformat("Build configuration: %s.", String(", ").join(build_configuration)));
}

// Stable C ABI used only by the matching minigame template driver.
extern "C" EMSCRIPTEN_KEEPALIVE int godot_minigame_startup_abi_version() {
	return 1;
}

extern "C" EMSCRIPTEN_KEEPALIVE int godot_minigame_startup_policy_schema_version() {
	return 1;
}

extern "C" EMSCRIPTEN_KEEPALIVE int godot_minigame_startup_policy_bits() {
	return MinigameStartup::policy_bits();
}

extern "C" EMSCRIPTEN_KEEPALIVE int godot_minigame_startup_prepare(int p_abi_version) {
	startup_abi_ready = p_abi_version == 1;
	return startup_abi_ready ? 1 : 0;
}

extern "C" EMSCRIPTEN_KEEPALIVE int godot_minigame_startup_status() {
	return startup_status;
}

extern "C" EMSCRIPTEN_KEEPALIVE int godot_minigame_startup_stage() {
	return startup_stage;
}

extern "C" EMSCRIPTEN_KEEPALIVE void godot_minigame_startup_cancel() {
	if (startup_status == MINIGAME_STARTUP_RUNNING) {
		// The scheduler observes this only between startup steps. A blocking
		// WebGL call already in progress is never interrupted.
		startup_cancel_requested = true;
	}
}

extern "C" EMSCRIPTEN_KEEPALIVE int godot_minigame_startup_dispose() {
	if (startup_status != MINIGAME_STARTUP_CANCELLED && startup_status != MINIGAME_STARTUP_ERROR) {
		return 0;
	}
	if (!os) {
		return 0;
	}
	// The JS driver calls this only after it has observed the terminal status.
	// The platform shutdown hook removes listeners and closes audio before the
	// runtime exits; any retry must create a new Module.
	schedule_runtime_dispose();
	return 1;
}

/// When calling main, it is assumed FS is setup and synced.
extern EMSCRIPTEN_KEEPALIVE int godot_web_main(int argc, char *argv[]) {
	MINIGAME_TRACE_SCOPE("lifecycle", "web_main");
	godot_init_profiler();

	os = new OS_Web();

#ifdef TOOLS_ENABLED
	WebToolsEditorPlugin::initialize();
#endif

	// We must override main when testing is enabled
	TEST_MAIN_OVERRIDE

	// Phase one loads project settings, including the minigame startup policy.
	// The synchronous path below still runs setup2() exactly as before.
	Error err = Main::setup(argv[0], argc - 1, &argv[1], false);

	// Proper shutdown in case of setup failure.
	if (err != OK) {
		startup_status = MINIGAME_STARTUP_ERROR;
		flush_startup_trace_once();
		schedule_runtime_dispose();
		if (err == ERR_HELP) { // Returned by --help and --version, so success.
			return EXIT_SUCCESS;
		}
		return EXIT_FAILURE;
	}

	if (MinigameStartup::is_staged()) {
		if (!startup_abi_ready) {
			ERR_PRINT("Minigame staged startup requires the matching template JS driver (ABI 1). Refusing to start a half-compatible engine.");
			stop_staged_startup(MINIGAME_STARTUP_ERROR);
			schedule_runtime_dispose();
			return EXIT_FAILURE;
		}

		startup_status = MINIGAME_STARTUP_RUNNING;
		startup_stage = MINIGAME_STAGE_SETUP2_PRE_RENDER;
		emscripten_set_main_loop(startup_loop_callback, -1, false);
		MINIGAME_TRACE_POINT("lifecycle", "startup_scheduled");
		return EXIT_SUCCESS;
	}

	// Default path: same phase order and synchronous behavior as upstream.
	startup_status = MINIGAME_STARTUP_RUNNING;
	err = Main::setup2(true);
	if (err != OK) {
		startup_status = MINIGAME_STARTUP_ERROR;
		flush_startup_trace_once();
		schedule_runtime_dispose();
		return EXIT_FAILURE;
	}
	start_game_main_loop(true);

	return os->get_exit_code();
}
