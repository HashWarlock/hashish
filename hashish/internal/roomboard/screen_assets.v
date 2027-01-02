module roomboard

import encoding.html
import encoding.utf8

// All resources are local. Serve the CSS and ES module using the
// authenticated host's asset routes. No embedded credentials or scripts.
pub fn screen_shell(title string) !string {
	if title.len > 2048 || title.contains('\x00') || !utf8.validate_str(title) {
		return error(invalid)
	}
	return $embed_file('@VMODROOT/hashish/internal/roomboard/screen.html').to_string()
		.replace('<!-- brand -->', $embed_file('@VMODROOT/docs/vroom/brand/vroom.svg').to_string())
		.replace('<!-- title -->', html.escape(title))
}

pub fn screen_styles() string {
	return $embed_file('@VMODROOT/hashish/internal/roomboard/screen.css').to_string()
}

pub fn screen_module() string {
	return $embed_file('@VMODROOT/hashish/internal/roomboard/screen.mjs').to_string()
}
