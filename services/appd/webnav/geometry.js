// Spatial navigation geometry. No DOM access, so it can be unit tested in Node.
(function (root) {
  "use strict";

  const AXIS = {
    left: { start: "left", end: "right", sign: -1, crossStart: "top", crossEnd: "bottom" },
    right: { start: "left", end: "right", sign: 1, crossStart: "top", crossEnd: "bottom" },
    up: { start: "top", end: "bottom", sign: -1, crossStart: "left", crossEnd: "right" },
    down: { start: "top", end: "bottom", sign: 1, crossStart: "left", crossEnd: "right" },
  };

  // Cost of moving from one rectangle to another, or Infinity when `to` is not in that direction.
  function cost(from, to, dir) {
    const a = AXIS[dir];
    const fromCentre = (from[a.start] + from[a.end]) / 2;
    const toCentre = (to[a.start] + to[a.end]) / 2;
    if ((toCentre - fromCentre) * a.sign <= 1) return Infinity;

    // Edges may overlap a little (padding, negative margins), but not by more than half of the smaller box.
    const gap = a.sign > 0 ? to[a.start] - from[a.end] : from[a.start] - to[a.end];
    const smaller = Math.min(from[a.end] - from[a.start], to[a.end] - to[a.start]);
    if (gap < -smaller / 2) return Infinity;

    const overlap =
      Math.min(from[a.crossEnd], to[a.crossEnd]) - Math.max(from[a.crossStart], to[a.crossStart]);
    const main = Math.max(0, gap);
    if (overlap > 0) {
      // In the same row or column: nearest first, and prefer the better aligned of two equally near items.
      const misaligned = Math.abs(from[a.crossStart] - to[a.crossStart]);
      return main + Math.min(misaligned, 400) * 0.1;
    }
    // Leaving a row sideways feels wrong on a TV, so left and right need a nearly level target.
    const crossGap = -overlap;
    if ((dir === "left" || dir === "right") && crossGap > (from[a.crossEnd] - from[a.crossStart]) * 1.5) {
      return Infinity;
    }
    return main + crossGap * 2.5 + 60;
  }

  // Index of the best target in `rects`, or -1.
  function best(from, rects, dir) {
    let index = -1;
    let lowest = Infinity;
    rects.forEach((r, i) => {
      const c = cost(from, r, dir);
      if (c < lowest) {
        lowest = c;
        index = i;
      }
    });
    return index;
  }

  // Index of the rectangle whose centre is nearest to a point, or -1.
  function nearest(x, y, rects) {
    let index = -1;
    let lowest = Infinity;
    rects.forEach((r, i) => {
      const dx = Math.max(r.left - x, 0, x - r.right);
      const dy = Math.max(r.top - y, 0, y - r.bottom);
      const d = dx * dx + dy * dy;
      if (d < lowest) {
        lowest = d;
        index = i;
      }
    });
    return index;
  }

  root.TVGeometry = { cost, best, nearest };
  if (typeof module !== "undefined") module.exports = root.TVGeometry;
})(globalThis);
