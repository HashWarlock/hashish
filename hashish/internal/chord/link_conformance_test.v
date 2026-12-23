module chord

import encoding.hex
import hashish.internal.model { encode, parse_json }
import json2

struct LinkReference {
	revision        string
	frames          []LinkExample
	lengths         []LinkLength
	rejected_text   []string
	rejected_binary []string
	malformed_parts []string
	channels        []ChannelReplay
}

struct LinkExample {
	kind     string
	tuple    string
	binary   string
	split    bool
	segments []string
}

struct LinkLength {
	unit   string
	count  int
	prefix string
}

fn link_reference() !LinkReference {
	input := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-link.json').to_string()
	reference := json2.decode[LinkReference](input, strict: true)!
	assert reference.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return reference
}

// Construct input independently of either V codec. Check both exact
// encodings, decoded tuple and segments, then both cross-codec routes.
fn check_link_pair(label string, tuple string, split bool, segments [][]u8, binary []u8) ! {
	frame := LinkFrame{
		tuple:    parse_json(tuple)!.as_array()
		segments: segments
	}
	mut text := tuple.bytes()
	if split {
		text << `\n`
		for segment in segments { text << segment }
	}
	as_text := encode_text(frame) or { return error(label + ' encode_text ' + err.msg()) }
	assert as_text == text, label
	assert describe_message(frame)! == tuple, label
	as_binary := encode_binary(frame) or { return error(label + ' encode_binary ' + err.msg()) }
	assert as_binary == binary, label
	from_text := decode_text(text) or { return error(label + ' decode_text ' + err.msg()) }
	from_binary := decode_binary(binary) or { return error(label + ' decode_binary ' + err.msg()) }
	assert encode(json2.Any(from_text.tuple)) == tuple, label
	assert encode(json2.Any(from_binary.tuple)) == tuple, label
	assert from_text.segments == segments, label
	assert from_binary.segments == segments, label
	assert encode_text(from_binary)! == text, label
	assert encode_binary(from_text)! == binary, label
}

fn test_chord_link_pinned_bytes() ! {
	reference := link_reference()!
	assert reference.frames.len == 85
	mut kinds := map[string]bool{}
	for i, sample in reference.frames {
		kinds[sample.kind] = true
		mut segments := [][]u8{}
		for segment in sample.segments {
			segments << hex.decode(segment)!
		}
		check_link_pair(sample.kind + ' ' + i.str(), sample.tuple, sample.split, segments,
			hex.decode(sample.binary)!)!
	}
	assert kinds.len == 20
	assert reference.lengths.len == 4
	for i, sample in reference.lengths {
		part := '"' + sample.unit.repeat(sample.count) + '"'
		tuple := '["r",7,[0,' + part + ']]'
		mut binary := hex.decode(sample.prefix)!
		binary << part.bytes()
		check_link_pair('length ' + i.str(), tuple, false, [], binary)!
	}
}

fn test_chord_link_rejects_pinned_malformed_data() ! {
	reference := link_reference()!
	assert reference.rejected_text.len == 29
	assert reference.rejected_binary.len == 20
	for i, sample in reference.rejected_text {
		if _ := decode_text(hex.decode(sample)!) {
			assert false, 'accepted malformed text ' + i.str()
		}
	}
	for i, sample in reference.rejected_binary {
		if _ := decode_binary(hex.decode(sample)!) {
			assert false, 'accepted malformed binary ' + i.str()
		}
	}
	// Pi's binary relay can defer rejection of opaque plain parts until
	// parsePart. V builds a JSON tuple and rejects them during decoding.
	assert reference.malformed_parts.len == 2
	for sample in reference.malformed_parts {
		if _ := decode_binary(hex.decode(sample)!) {
			assert false, 'accepted malformed plain part'
		}
	}
	// The generator also verifies that Pi rejects each of these prefixes.
	// Empty segment lists permit a missing LF, so truncate text within the tuple.
	mut cuts := 0
	for i, sample in reference.frames {
		tuple := sample.tuple.bytes()
		binary := hex.decode(sample.binary)!
		for n in 0 .. tuple.len {
			if _ := decode_text(tuple[..n]) {
				assert false, 'accepted text prefix ' + i.str() + '/' + n.str()
			}
		}
		for n in 0 .. binary.len {
			if _ := decode_binary(binary[..n]) {
				assert false, 'accepted binary prefix ' + i.str() + '/' + n.str()
			}
		}
		cuts += tuple.len + binary.len
	}
	assert cuts == 8394
}

struct ChannelReplay {
	name  string
	codec string
	local string
	peer  string
	steps []ChannelStep
}

struct ChannelStep {
	op      string
	data    string
	now     i64
	paused  i64
	token   u64
	events  []string
	state   string
	calls   i64
	waiting bool
}

fn channel_action(mut c LinkChannel, codec LinkCodec, step ChannelStep) ![]LinkEffect {
	match step.op {
		'start' { return c.start()! }
		'send' { return c.send(codec.decode(hex.decode(step.data)!)!)! }
		'receive' { return c.receive(hex.decode(step.data)!, step.now)! }
		'tick' { return c.tick(step.now, step.paused)! }
		'fence' { return c.fence(step.token)! }
		'cancel' {
			c.cancel_fence(step.token)
			return []
		}
		'resume', 'reject' { return c.resume(step.token, step.op == 'resume')! }
		'close' { return c.close()! }
		'peer' { return c.peer_closed()! }
		else { return error('Unrecognized Chord replay action') }
	}
}

// The pin records transport writes as exact hex, application callbacks
// as re-encoded frames with sequential delivery tokens, fence completions
// by token, and open/close notifications by reason. Compare effects in order
// after every action along with public lifecycle, peer and promise state.
// Private queue counters, metrics, error strings and transport I/O are outside
// this comparison. The V channel always validates envelopes.
fn test_chord_pinned_channel_replays() ! {
	reference := link_reference()!
	assert reference.channels.len == 38
	mut actions := 0
	for replay in reference.channels {
		codec := match replay.codec {
			'text' { LinkCodec.text }
			'binary' { LinkCodec.binary }
			else { return error('Unrecognized Chord codec') }
		}
		mut channel := link_channel(LinkChannelOptions{
			codec:       codec
			incarnation: replay.local
			calls:       i64(4)
		}, 0)!
		for i, step in replay.steps {
			actions++
			label := replay.codec + ' ' + replay.name + ' ' + i.str() + ' ' + step.op
			effects := channel_action(mut channel, codec, step) or {
				return error(label + ' ' + err.msg())
			}
			mut observed := []string{}
			for effect in effects {
				match effect.kind {
					.write { observed << 'write/' + effect.data.hex() }
					.opened { observed << 'opened' }
					.fenced { observed << 'fenced/' + effect.token.str() }
					.message {
						wire := codec.encode(effect.frame)!
						observed << 'message/' + effect.token.str() + '/' + wire.hex()
					}
					.closed {
						observed << 'closed/' + effect.reason.str()
						assert (effect.problem != '') == (effect.reason == .protocol), label
					}
				}
			}
			assert observed == step.events, label
			state := channel.status()
			peer := if step.state == 'open' { replay.peer } else { '' }
			calls := state.peer_calls or { i64(0) }
			assert state.state.str() == step.state, label
			assert state.peer == peer && calls == step.calls, label
			assert state.waiting == step.waiting, label
		}
	}
	assert actions == 216
}
