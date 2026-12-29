module messages

pub fn status() string {
	return $embed_file('status.txt').to_string().trim_space()
}
