/*
 * LUT files in a video editor. Loaded right after chimerafx-engine.js, by the app and by the Studio's page.
 *
 * A .cube file is made for the values in a video picture, and that is what every editor gives it. ChimeraFX works with
 * sRGB values: a little different numbers for the same light, and for footage in a log curve that is half a stop. So a
 * LUT read here gets a table in front of it that turns sRGB back into video values, and its own colors are kept as sRGB.
 * Then it does to a clip what it does everywhere else.
 */
(function (root) {
  'use strict';
  var L = root.ChimeraFX.lut, C = root.ChimeraFX.color, parse = L.parseCube, GAMMA = 251 / 128;

  // The curve macOS shows video with, as in LookShaders.swift.
  function toSrgb(v) { return v > 0 ? C.linearToSrgb(Math.max(v / 16, Math.pow(v, GAMMA))) : 0; }
  function toVideo(s) { var light = C.srgbToLinear(s); return Math.min(light * 16, Math.pow(light, 1 / GAMMA)); }

  /** A table for each channel alone, from `lo` to `hi` in video values: what `f` makes of them. */
  function curves(points, lo, hi, f) {
    var from = lo.map(toSrgb), to = hi.map(toSrgb), data = new Float32Array(points * 3);
    for (var i = 0; i < points; i++) {
      for (var c = 0; c < 3; c++) data[i * 3 + c] = f(toVideo(from[c] + (to[c] - from[c]) * i / (points - 1)), c);
    }
    return { size: points, data: data, domainMin: from, domainMax: to };
  }

  /** A color table with points in between, up to 17 a side: a coarse one is long straight lines, and those are bent in sRGB. */
  function fine(cube) {
    var each = Math.ceil(16 / (cube.size - 1)), n = (cube.size - 1) * each + 1;
    if (each < 2) return cube;
    var plain = { size: cube.size, data: cube.data }, data = new Float32Array(n * n * n * 3), out = [0, 0, 0], p = 0;
    for (var b = 0; b < n; b++) for (var g = 0; g < n; g++) for (var r = 0; r < n; r++, p += 3) {
      data.set(L.sampleCube(plain, r / (n - 1), g / (n - 1), b / (n - 1), out), p);
    }
    return Object.assign({}, cube, { size: n, data: data });
  }

  L.parseCube = function (text) {
    var cube = parse(text), out = [0, 0, 0];
    // What ChimeraFX exports itself is for sRGB values already.
    if (/^\s*#\s*Created with ChimeraFX/.test(text)) return cube;
    var own = cube.kind === '1d' ? cube : cube.shaper, first = own && Object.assign({}, own, { kind: '1d', shaper: null });
    function own1d(v, c) { return first ? L.sampleCube(first, v, v, v, out)[c] : v; }
    var points = first ? Math.min(16384, Math.max(1024, 4 * first.size)) : 1024, from = own || cube;
    if (cube.kind === '1d') return Object.assign(curves(points, from.domainMin, from.domainMax, function (v, c) { return toSrgb(own1d(v, c)); }), { kind: '1d', title: cube.title });
    cube = fine(cube);
    cube.shaper = curves(points, from.domainMin, from.domainMax, own1d);
    cube.data = cube.data.map(toSrgb);
    return cube;
  };
})(globalThis);
