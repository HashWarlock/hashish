-- Keep every existing palette, layout and revision. In system mode the stored
-- theme is the light choice. Midnight is resolved by the viewer's device.
ALTER TABLE dashboard_state ADD COLUMN follow_system INTEGER NOT NULL DEFAULT 0
  CHECK (follow_system = 0 OR (follow_system = 1 AND theme IN ('paper', 'grove')));
