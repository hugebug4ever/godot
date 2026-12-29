/**************************************************************************/
/*  minigame_startup.cpp                                                  */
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

#include "core/minigame_startup.h"

#include "core/config/project_settings.h"

namespace {

MinigameStartupPolicy startup_policy;

bool _setting_bool(const String &p_name, bool p_default) {
	ProjectSettings *ps = ProjectSettings::get_singleton();
	if (!ps->has_setting(p_name)) {
		return p_default;
	}
	return bool(ps->get_setting(p_name, p_default));
}

String _setting_string(const String &p_name, const String &p_default) {
	ProjectSettings *ps = ProjectSettings::get_singleton();
	if (!ps->has_setting(p_name)) {
		return p_default;
	}
	return String(ps->get_setting(p_name, p_default));
}

} // namespace

namespace MinigameStartup {

MinigameStartupPolicy &policy() {
	return startup_policy;
}

void refresh_policy_from_settings() {
	startup_policy = MinigameStartupPolicy();
#ifdef WEB_ENABLED
	// Only the web driver implements the staged scheduler. Native builds must
	// continue to run the original synchronous setup even if the project is
	// shared with a web/minigame export.
	startup_policy.staged = _setting_string("minigame/startup/scheduling", "sync") == "staged";
#endif
	startup_policy.defer_scene_shaders = _setting_bool("minigame/startup/defer_scene_shaders", false);
	startup_policy.defer_basisu = _setting_bool("minigame/startup/defer_basisu", false);
	startup_policy.defer_tls_certificates = _setting_bool("minigame/startup/defer_tls_certificates", false);
	startup_policy.skip_web_icon = _setting_bool("minigame/startup/skip_web_icon", false);
}

int policy_bits() {
	int bits = 0;
	if (startup_policy.staged) {
		bits |= 1 << 0;
	}
	if (startup_policy.defer_scene_shaders) {
		bits |= 1 << 1;
	}
	if (startup_policy.defer_basisu) {
		bits |= 1 << 2;
	}
	if (startup_policy.defer_tls_certificates) {
		bits |= 1 << 3;
	}
	if (startup_policy.skip_web_icon) {
		bits |= 1 << 4;
	}
	return bits;
}

} // namespace MinigameStartup
