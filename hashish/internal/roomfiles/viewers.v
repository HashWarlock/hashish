module roomfiles

// Name hints for the Files plugin. None of these descriptors permits a
// read, opens a viewer or certifies bytes for rendering. See Pi file-type.ts
// and viewer-pick.ts at the revision in docs/vroom/upstream.json.
pub struct FileType {
pub:
	extension string
	mime      string
	kind      string
}

pub struct FileViewer {
pub:
	viewer     string
	extensions []string
	holds      string
}

pub struct FileView {
pub:
	has_extension bool
	extension     string
	mime          string
	kind          string
	listed        []string
	viewers       []string
	duplicates    []string
}

// Keep the declaration order for contributions and for the media lists.
// SVG has a MIME type but is never classified as an inert picture.
const known_files = [
	FileType{'png', 'image/png', 'image'},
	FileType{'jpg', 'image/jpeg', 'image'},
	FileType{'jpeg', 'image/jpeg', 'image'},
	FileType{'gif', 'image/gif', 'image'},
	FileType{'webp', 'image/webp', 'image'},
	FileType{'avif', 'image/avif', 'image'},
	FileType{'bmp', 'image/bmp', 'image'},
	FileType{'ico', 'image/x-icon', 'image'},
	FileType{'mp3', 'audio/mpeg', 'audio'},
	FileType{'m4a', 'audio/mp4', 'audio'},
	FileType{'aac', 'audio/aac', 'audio'},
	FileType{'wav', 'audio/wav', 'audio'},
	FileType{'flac', 'audio/flac', 'audio'},
	FileType{'ogg', 'audio/ogg', 'audio'},
	FileType{'oga', 'audio/ogg', 'audio'},
	FileType{'opus', 'audio/ogg', 'audio'},
	FileType{'mp4', 'video/mp4', 'video'},
	FileType{'m4v', 'video/mp4', 'video'},
	FileType{'mov', 'video/quicktime', 'video'},
	FileType{'webm', 'video/webm', 'video'},
	FileType{'ogv', 'video/ogg', 'video'},
	FileType{'html', 'text/html', 'page'},
	FileType{'htm', 'text/html', 'page'},
	FileType{'svg', 'image/svg+xml', 'named'},
	FileType{'pdf', 'application/pdf', 'named'},
	FileType{'css', 'text/css', 'named'},
	FileType{'js', 'text/javascript', 'named'},
	FileType{'mjs', 'text/javascript', 'named'},
	FileType{'json', 'application/json', 'named'},
	FileType{'md', 'text/markdown', 'named'},
	FileType{'markdown', 'text/markdown', 'named'},
	FileType{'txt', 'text/plain', 'named'},
	FileType{'csv', 'text/csv', 'named'},
	FileType{'xml', 'application/xml', 'named'},
	FileType{'yaml', 'application/yaml', 'named'},
	FileType{'yml', 'application/yaml', 'named'},
	FileType{'toml', 'application/toml', 'named'},
	FileType{'zip', 'application/zip', 'named'},
	FileType{'gz', 'application/gzip', 'named'},
	FileType{'tar', 'application/x-tar', 'named'},
	FileType{'wasm', 'application/wasm', 'named'},
]

pub fn file_types() []FileType {
	return known_files.clone()
}

pub fn file_extensions(kind string) []string {
	return known_files.filter(it.kind == kind).map(it.extension)
}

// Resolve only the supplied host table. An absent or unregistered suffix
// has no entry, even when the built-in table knows it.
pub fn (view FileView) type_in(types map[string]string) ?string {
	if !view.has_extension { return none }
	return types[view.extension] or { return none }
}

// The caller supplies one display name and contributions in plugin order.
// The first contribution with an ID wins, even when it does not match this
// particular file. The host can report the remaining conflicts.
pub fn file_view(name string, registered []FileViewer, text string) !FileView {
	if text == '' { return error(unavailable) }
	dot := name.last_index('.') or { -1 }
	ext := if dot > 0 { name[dot + 1..].to_lower() } else { '' }
	mut file := FileType{}
	for known in known_files {
		if known.extension == ext {
			file = known
			break
		}
	}
	mut seen := map[string]bool{}
	mut listed := []string{}
	mut duplicates := []string{}
	mut binary := false
	for item in registered {
		if item.viewer == '' || item.holds !in ['text', 'bytes'] { return error(unavailable) }
		if item.viewer in seen {
			duplicates << item.viewer
			continue
		}
		seen[item.viewer] = true
		if dot <= 0 || ext !in item.extensions { continue }
		listed << item.viewer
		binary = binary || item.holds == 'bytes'
	}
	mut viewers := listed.clone()
	if !binary { viewers << text }
	return FileView{
		has_extension: dot > 0
		extension:     ext
		mime:          file.mime
		kind:          file.kind
		listed:        listed
		viewers:       viewers
		duplicates:    duplicates
	}
}
