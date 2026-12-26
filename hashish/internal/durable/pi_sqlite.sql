-- version 0
CREATE TABLE PiPrefix_durable_schema (
			singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
			version INTEGER NOT NULL CHECK (version >= 0)
		) STRICT;
INSERT INTO PiPrefix_durable_schema (singleton, version) VALUES (1, 0);
-- version 1
CREATE TABLE PiPrefix_durable_metadata (
			singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
			next_id TEXT NOT NULL,
			next_seq INTEGER NOT NULL
		) STRICT;
INSERT INTO PiPrefix_durable_metadata (singleton, next_id, next_seq) VALUES (1, '2', 1);
CREATE TABLE PiPrefix_record_ids (
			id INTEGER PRIMARY KEY,
			record_type TEXT NOT NULL CHECK (record_type IN ('conversation', 'entry', 'task', 'submission', 'document'))
		) STRICT;
CREATE TABLE PiPrefix_conversations (
			id INTEGER PRIMARY KEY,
			owner_conversation_id INTEGER,
			owner_task_id INTEGER,
			record TEXT NOT NULL CHECK (json_valid(record))
		) STRICT;
CREATE INDEX PiPrefix_conversations_by_owner_conversation ON PiPrefix_conversations (owner_conversation_id, id);
CREATE INDEX PiPrefix_conversations_by_owner_task ON PiPrefix_conversations (owner_task_id, id);
CREATE TABLE PiPrefix_entries (
			id INTEGER PRIMARY KEY,
			conversation_id INTEGER NOT NULL,
			head INTEGER,
			commit_seq INTEGER NOT NULL,
			record TEXT NOT NULL CHECK (json_valid(record))
		) STRICT;
CREATE INDEX PiPrefix_entries_by_conversation ON PiPrefix_entries (conversation_id, id DESC);
CREATE INDEX PiPrefix_entry_heads_by_conversation ON PiPrefix_entries (conversation_id, id DESC) WHERE head IS NOT NULL;
CREATE TABLE PiPrefix_tasks (
			id INTEGER PRIMARY KEY,
			conversation_id INTEGER NOT NULL,
			kind TEXT NOT NULL,
			status TEXT NOT NULL CHECK (status IN ('pending', 'running', 'waiting', 'completing', 'terminal')),
			abort_requested INTEGER NOT NULL CHECK (abort_requested IN (0, 1)),
			background INTEGER NOT NULL CHECK (background IN (0, 1)),
			record TEXT NOT NULL CHECK (json_valid(record))
		) STRICT;
CREATE INDEX PiPrefix_tasks_by_status ON PiPrefix_tasks (status, id);
CREATE INDEX PiPrefix_tasks_by_conversation ON PiPrefix_tasks (conversation_id, id);
CREATE INDEX PiPrefix_tasks_by_kind ON PiPrefix_tasks (kind, id);
CREATE INDEX PiPrefix_tasks_by_abort_requested ON PiPrefix_tasks (abort_requested, id);
CREATE INDEX PiPrefix_tasks_by_background ON PiPrefix_tasks (background, id);
CREATE TABLE PiPrefix_submissions (
			id INTEGER PRIMARY KEY,
			conversation_id INTEGER NOT NULL,
			request_id TEXT,
			status TEXT NOT NULL CHECK (status IN ('queued', 'placed', 'done', 'unanswered')),
			record TEXT NOT NULL CHECK (json_valid(record))
		) STRICT;
CREATE INDEX PiPrefix_submissions_by_request ON PiPrefix_submissions (conversation_id, request_id);
CREATE INDEX PiPrefix_submissions_by_conversation ON PiPrefix_submissions (conversation_id, id);
CREATE INDEX PiPrefix_submissions_by_status ON PiPrefix_submissions (status, id);
CREATE TABLE PiPrefix_documents (
			id INTEGER PRIMARY KEY,
			kind TEXT NOT NULL,
			family INTEGER NOT NULL CHECK (family IN (0, 1)),
			key_value TEXT NOT NULL,
			scope_kind TEXT NOT NULL CHECK (scope_kind IN ('session', 'conversation', 'task')),
			owner_id INTEGER NOT NULL,
			created_at INTEGER NOT NULL,
			retired_at INTEGER,
			record TEXT NOT NULL CHECK (json_valid(record))
		) STRICT;
CREATE INDEX PiPrefix_documents_by_address
			ON PiPrefix_documents (kind, scope_kind, owner_id, family, key_value, created_at DESC, retired_at);
CREATE INDEX PiPrefix_documents_by_scope ON PiPrefix_documents (scope_kind, owner_id, id);
CREATE INDEX PiPrefix_documents_by_scope_kind ON PiPrefix_documents (scope_kind, owner_id, kind, id);
CREATE TABLE PiPrefix_document_revisions (
			document_id INTEGER NOT NULL,
			seq INTEGER NOT NULL,
			kind TEXT NOT NULL CHECK (kind IN ('base', 'delta')),
			version INTEGER NOT NULL,
			content TEXT NOT NULL CHECK (json_valid(content)),
			PRIMARY KEY (document_id, seq)
		) STRICT;
CREATE INDEX PiPrefix_document_revisions_by_kind ON PiPrefix_document_revisions (document_id, kind, seq DESC);
-- version 2
CREATE TABLE PiPrefix_tasks_v2 (
			id INTEGER PRIMARY KEY,
			conversation_id INTEGER NOT NULL,
			kind TEXT NOT NULL,
			status TEXT NOT NULL CHECK (status IN ('pending', 'running', 'waiting', 'sleeping', 'completing', 'terminal')),
			abort_requested INTEGER NOT NULL CHECK (abort_requested IN (0, 1)),
			background INTEGER NOT NULL CHECK (background IN (0, 1)),
			record TEXT NOT NULL CHECK (json_valid(record))
		) STRICT;
INSERT INTO PiPrefix_tasks_v2 (id, conversation_id, kind, status, abort_requested, background, record)
			SELECT id, conversation_id, kind, status, abort_requested, background, record FROM PiPrefix_tasks;
DROP TABLE PiPrefix_tasks;
ALTER TABLE PiPrefix_tasks_v2 RENAME TO PiPrefix_tasks;
CREATE INDEX PiPrefix_tasks_by_status ON PiPrefix_tasks (status, id);
CREATE INDEX PiPrefix_tasks_by_conversation ON PiPrefix_tasks (conversation_id, id);
CREATE INDEX PiPrefix_tasks_by_kind ON PiPrefix_tasks (kind, id);
CREATE INDEX PiPrefix_tasks_by_abort_requested ON PiPrefix_tasks (abort_requested, id);
CREATE INDEX PiPrefix_tasks_by_background ON PiPrefix_tasks (background, id);
-- version 3
CREATE TABLE PiPrefix_durable_schema_v3_check (refused INTEGER
			CONSTRAINT "an indexed string holds a lone surrogate or NUL, which plain text cannot keep" CHECK (refused = 0));
INSERT INTO PiPrefix_durable_schema_v3_check SELECT
			(SELECT count(*) FROM PiPrefix_tasks WHERE (replace(kind, '\\', '') GLOB '*\ud[89a-f]*' OR replace(kind, '\\', '') GLOB '*\u0000*'))
			+ (SELECT count(*) FROM PiPrefix_submissions WHERE request_id IS NOT NULL AND (replace(request_id, '\\', '') GLOB '*\ud[89a-f]*' OR replace(request_id, '\\', '') GLOB '*\u0000*'))
			+ (SELECT count(*) FROM PiPrefix_documents WHERE (replace(kind, '\\', '') GLOB '*\ud[89a-f]*' OR replace(kind, '\\', '') GLOB '*\u0000*') OR (replace(key_value, '\\', '') GLOB '*\ud[89a-f]*' OR replace(key_value, '\\', '') GLOB '*\u0000*'));
DROP TABLE PiPrefix_durable_schema_v3_check;
UPDATE PiPrefix_tasks SET kind = json_extract(kind, '$');
UPDATE PiPrefix_submissions SET request_id = json_extract(request_id, '$') WHERE request_id IS NOT NULL;
UPDATE PiPrefix_documents SET kind = json_extract(kind, '$'), key_value = json_extract(key_value, '$');
