CREATE TABLE board_state (
  run TEXT PRIMARY KEY NOT NULL,
  revision INTEGER NOT NULL CHECK (revision > 0),
  ordering TEXT NOT NULL,
  reviewed TEXT NOT NULL
);
