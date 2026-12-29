/**************************************************************************/
/*  minigame_startup.h                                                    */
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

// Minigame startup policy read from project.godot:
//
// [minigame]
// startup/scheduling="sync"            # or "staged"
// startup/defer_scene_shaders=false
// startup/defer_basisu=false
// startup/defer_tls_certificates=false
// startup/skip_web_icon=false
//
// Every switch defaults to the original eager/synchronous behavior.

struct MinigameStartupPolicy {
	bool staged = false;
	bool defer_scene_shaders = false;
	bool defer_basisu = false;
	bool defer_tls_certificates = false;
	bool skip_web_icon = false;
};

namespace MinigameStartup {

MinigameStartupPolicy &policy();
void refresh_policy_from_settings();
int policy_bits();

inline bool is_staged() {
	return policy().staged;
}

inline bool defer_scene_shaders() {
	return policy().defer_scene_shaders;
}

inline bool defer_basisu() {
	return policy().defer_basisu;
}

inline bool defer_tls_certificates() {
	return policy().defer_tls_certificates;
}

inline bool skip_web_icon() {
	return policy().skip_web_icon;
}

} // namespace MinigameStartup
