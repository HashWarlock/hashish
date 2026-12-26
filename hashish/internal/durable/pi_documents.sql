CREATE TABLE chord_documents (
				id INTEGER PRIMARY KEY,
				owner TEXT NOT NULL,
				namespace TEXT NOT NULL,
				kind TEXT NOT NULL,
				key TEXT NOT NULL,
				history TEXT NOT NULL CHECK (history IN ('none', 'latest', 'rewindable')),
				created_at INTEGER NOT NULL,
				retired_at INTEGER,
				meta TEXT,
				revision INTEGER NOT NULL,
				version INTEGER NOT NULL,
				fingerprint TEXT NOT NULL
			, host TEXT) STRICT;
CREATE TABLE chord_meta (
				singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
				last_seq INTEGER NOT NULL,
				next_id INTEGER NOT NULL,
				outbox INTEGER NOT NULL CHECK (outbox IN (0, 1)),
				outbox_floor INTEGER NOT NULL
			) STRICT;
CREATE TABLE chord_outbox (
				seq INTEGER PRIMARY KEY,
				format INTEGER NOT NULL,
				next_id INTEGER NOT NULL,
				writes TEXT NOT NULL
			) STRICT;
CREATE TABLE chord_revisions (
				document_id INTEGER NOT NULL,
				seq INTEGER NOT NULL,
				kind TEXT NOT NULL CHECK (kind IN ('base', 'delta')),
				version INTEGER NOT NULL,
				content TEXT NOT NULL,
				PRIMARY KEY (document_id, seq)
			) STRICT, WITHOUT ROWID;
CREATE TABLE chord_store_schema (
			singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
			version INTEGER NOT NULL CHECK (version >= 0)
		) STRICT;
CREATE TABLE chord_tables (name TEXT PRIMARY KEY, definition TEXT NOT NULL) STRICT, WITHOUT ROWID;
CREATE INDEX chord_documents_address ON chord_documents (owner, namespace, kind, key, created_at);
CREATE INDEX chord_documents_host ON chord_documents (host) WHERE host IS NOT NULL;
CREATE UNIQUE INDEX chord_documents_live ON chord_documents (owner, namespace, kind, key)
				WHERE retired_at IS NULL;
CREATE INDEX chord_documents_scope ON chord_documents (owner, namespace, id);
CREATE INDEX chord_revisions_bases ON chord_revisions (document_id, seq) WHERE kind = 'base';
