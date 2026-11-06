/** Clockwise degrees from true north to the direction a→b. */
export function roadBearingDeg(a: { lon: number; lat: number }, b: { lon: number; lat: number }) {
  const lat = ((a.lat + b.lat) / 2) * (Math.PI / 180);
  const east = (b.lon - a.lon) * Math.cos(lat);
  const north = b.lat - a.lat;
  const deg = (Math.atan2(east, north) * 180) / Math.PI;
  return (deg + 360) % 360;
}

const COMPASS = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"] as const;

export function bearingWords(deg: number) {
  const wrapped = ((deg % 360) + 360) % 360;
  return COMPASS[Math.round(wrapped / 45) % 8];
}

/** The road runs both ways, so 84° and 264° are the same street. */
export function streetRuns(deg: number) {
  const axis = ((deg % 180) + 180) % 180;
  if (axis < 22.5 || axis >= 157.5) return "north–south";
  if (axis < 67.5) return "north-east–south-west";
  if (axis < 112.5) return "east–west";
  return "north-west–south-east";
}
