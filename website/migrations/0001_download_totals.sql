CREATE TABLE download_totals (
  day TEXT NOT NULL,
  placement TEXT NOT NULL,
  source TEXT NOT NULL,
  downloads INTEGER NOT NULL,
  bytes INTEGER NOT NULL,
  PRIMARY KEY (day, placement, source)
) WITHOUT ROWID;
