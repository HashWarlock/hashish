module roomplugins

// Plugin describes a known, already selected manifest. These are data only.
// A selection plan carries no runtime grant or executable entry point.
pub struct Plugin {
pub:
	name       string
	requires   []string
	facets     []string
	default_on bool
	tests      int
	layer      string
}

pub struct Base {
pub:
	name   string
	facets []string
}

pub struct Plan {
pub:
	base     []Base
	required []string
	deny     []string
	file_on  []string
	file_off []string
	switches map[string]bool
	plugins  []string
	on       bool
	leave    bool
}

pub struct State {
pub:
	name   string
	on     bool
	source string
	parent string
	seed   string
}

pub struct Problem {
pub:
	kind    string
	plugin  string
	through []string
	reason  string
}

pub struct Preview {
pub:
	states   []State
	also     []string
	problems []Problem
}
