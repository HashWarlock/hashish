CREATE TABLE dashboard_state (
  viewer TEXT PRIMARY KEY NOT NULL CHECK (length(viewer) = 64),
  revision INTEGER NOT NULL CHECK (revision BETWEEN 1 AND 2147483647),
  theme TEXT NOT NULL CHECK (theme IN ('paper', 'midnight', 'grove')),
  tiles TEXT NOT NULL CHECK (
    json_valid(tiles) AND json_type(tiles) = 'array' AND json_array_length(tiles) BETWEEN 1 AND 48
  )
);
