module roomfs

import crypto.sha256
import encoding.hex
import json2
import os
import strings
import time

struct AttachmentSweep {
	head   string
	repeat int
	tail   string
	vary   bool
	bytes  []int
	lines  []int
	digest string
}

struct AttachmentFixture {
	revision  string
	cases     int
	binary    int
	truncated int
	sweeps    []AttachmentSweep
}

// Each ordered digest includes refusals, displayed lines, truncation and
// every byte of the returned UTF-8. Vary one byte through all 256 values
// at critical positions inside valid and malformed multibyte sequences.
fn test_pinned_file_expansion() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfs/testdata/pi-file-expansion.json').to_string()
	f := json2.decode[AttachmentFixture](raw, strict: true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.sweeps.len == 58
	mut cases := 0
	mut binary := 0
	mut truncated := 0
	for i, sweep in f.sweeps {
		prefix := hex.decode(sweep.head)!.bytestr().repeat(sweep.repeat)
		suffix := hex.decode(sweep.tail)!.bytestr()
		count := if sweep.vary { 256 } else { 1 }
		mut records := strings.new_builder(1024)
		for b in 0 .. count {
			byte := if sweep.vary { [u8(b)].bytestr() } else { '' }
			input := prefix + byte + suffix
			for size in sweep.bytes {
				for lines in sweep.lines {
					cases++
					result := bounded_attachment(input, size, lines) or {
						assert err.msg() == 'Invalid attachment text'
						records.writeln('binary')
						binary++
						continue
					}
					assert result.content.len <= size && result.lines <= lines
					if size == 4096 && lines == 120 { assert attachment_text(input)! == result }
					if result.truncated { truncated++ }
					records.writeln('${result.lines},${int(result.truncated)},${result.content.bytes().hex()}')
				}
			}
		}
		assert sha256.hexhash(records.str()) == sweep.digest, 'File expansion sweep ${i}'
	}
	assert cases == f.cases && cases == 7885
	assert binary == f.binary && binary == 6043
	assert truncated == f.truncated && truncated == 1365
}

fn test_attachment_text_confines_the_source_before_expansion() ! {
	assert attachment_text('')! == AttachmentText{'', 1, false}
	assert attachment_text('\xef\xbb\xbfA\r\n')! == AttachmentText{'A\r\n', 2, false}
	assert attachment_text('x\n'.repeat(120))! == AttachmentText{'x\n'.repeat(119) + 'x', 120, true}
	for text in ['secret\x00', 'secret\xed\xa0\x80', 'secret\xc2', 'secret\xff'] {
		for prefix in ['', '\n'.repeat(120), 'x'.repeat(4096)] {
			if _ := attachment_text(prefix + text) {
				assert false
			} else {
				assert err.msg() == 'Invalid attachment text'
			}
		}
	}
	if _ := bounded_attachment('x', -1, 1) { assert false }
	if _ := bounded_attachment('x', 1, -1) { assert false }
}

struct ReplacementCase {
	content string
	edits   []Edit
	result  string
	refused bool
}

struct DocumentSweep {
	content string
	units   int
	digest  string
}

// A Pi input with no anchor contains just the text. An explicit zero
// start still names an attached selection.
struct DocumentNote {
	start ?int
	end   ?int
	text  string
}

struct CommentBatch {
	content  string
	document string
	name     string
	comments []DocumentNote
	quotes   []string
	xml      string
}

struct DocumentWorkload {
	content  string
	edits    []Edit
	comments []Comment
	edit     string
	review   string
}

struct DocumentFixture {
	revision     string
	document     string
	name         string
	note         string
	replacements []ReplacementCase
	intervals    int
	split_pairs  int
	sweeps       []DocumentSweep
	batches      []CommentBatch
	workload     DocumentWorkload
}

fn document_fixture() !DocumentFixture {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfs/testdata/pi-documents.json').to_string()
	fixture := json2.decode[DocumentFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return fixture
}

fn test_pinned_exact_replacement_batches() ! {
	fixture := document_fixture()!
	assert fixture.replacements.len == 53
	for i, example in fixture.replacements {
		result := replace_exact(example.content, example.edits) or {
			assert example.refused, 'Unexpected rejection at batch ${i}: ${err}'
			continue
		}
		assert !example.refused, 'Unexpected acceptance at batch ${i}'
		assert result == example.result
	}
}

// Check every nonempty UTF-16 interval of each short document. A digest
// covers the ordered range, refusal or exact quote, and encoded message.
fn test_pinned_quote_intervals() ! {
	fixture := document_fixture()!
	mut intervals := 0
	mut splits := 0
	for i, sweep in fixture.sweeps {
		mut records := strings.new_builder(1024)
		for start in 0 .. sweep.units {
			for end in start + 1 .. sweep.units + 1 {
				intervals++
				result := quote_comments(sweep.content, [Comment{start, end, fixture.note, false}]) or {
					records.writeln('${start},${end},refused')
					splits++
					continue
				}
				assert result.len == 1 && !result[0].deleted
				quote := result[0].quote.bytes().hex()
				digest := sha256.hexhash(comments_text(fixture.document, fixture.name, result))
				records.writeln('${start},${end},${quote},${digest}')
			}
		}
		assert sha256.hexhash(records.str()) == sweep.digest, 'Selection sweep ${i}'
	}
	assert intervals == fixture.intervals && intervals == 273
	assert splits == fixture.split_pairs && splits == 59
}

fn test_pinned_batched_quotes_and_markup() ! {
	fixture := document_fixture()!
	assert fixture.batches.len == 12
	mut detached := 0
	for i, batch in fixture.batches {
		mut comments := []Comment{cap: batch.comments.len}
		for note in batch.comments {
			if note.start == none {
				assert note.end == none
				comments << Comment{text: note.text, deleted: true}
			} else {
				comments << Comment{note.start?, note.end?, note.text, false}
			}
		}
		result := quote_comments(batch.content, comments)!
		assert result.len == comments.len && result.len == batch.quotes.len
		for j, quoted in result {
			input := comments[j]
			assert quoted.start == input.start && quoted.end == input.end && quoted.text == input.text
			assert quoted.deleted == input.deleted, 'Batch ${i}, deletion ${j}'
			if quoted.deleted {
				assert quoted.quote == ''
				detached++
			}
			assert sha256.hexhash(quoted.quote) == batch.quotes[j], 'Batch ${i}, quote ${j}'
		}
		assert sha256.hexhash(comments_text(batch.document, batch.name, result)) == batch.xml, 'Batch ${i}'
	}
	assert detached == 32
}

// Always verify the workload, then optionally measure each operation. The
// paired JS runner checks every output before reporting the distributions.
fn test_pinned_document_workload() ! {
	fixture := document_fixture()!
	sample := fixture.workload
	measure := os.getenv('HASHISH_DOCUMENT_BENCH') == '1'
	rounds := if measure { 110 } else { 1 }
	mut report := map[string]json2.Any{}
	for op in ['edit', 'review'] {
		expected := if op == 'edit' { sample.edit } else { sample.review }
		mut ns := []json2.Any{}
		for i in 0 .. rounds {
			timer := time.new_stopwatch()
			result := if op == 'edit' {
				replace_exact(sample.content, sample.edits)!
			} else {
				comments_text(fixture.document, fixture.name, quote_comments(sample.content, sample.comments)!)
			}
			elapsed := timer.elapsed().nanoseconds()
			if i >= 10 { ns << json2.Any(elapsed) }
			assert sha256.hexhash(result) == expected
		}
		report[op] = json2.Any({
			'hash': json2.Any(expected)
			'ns':   ns
		})
	}
	if measure { println(json2.encode(report)) }
}
