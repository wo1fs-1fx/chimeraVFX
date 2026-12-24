/*
 * What chimeraEDIT asks of the ChimeraFX engine. Loaded right after chimerafx-engine.js:
 * reading and checking looks, taking a look apart for the renderer, and baking its color.
 */
(function (root) {
  'use strict';
  var LS = root.ChimeraFX, K = LS.look, U = LS.util;
  var EDIT = root.ChimeraEDIT = { version: LS.VERSION };

  // Nobody puts more tools together than this, and every color of a table goes through all of them: thousands would keep a Mac busy for minutes.
  var MOST = 500;

  function clip(s) { s = String(s); return s.length > 40 ? s.slice(0, 40) + '…' : s; }
  function fail(why) { return new Error('This is not a ChimeraFX look: ' + why + '.'); }

  function ownTables() { return LS.lutLibrary.list().map(function (e) { return e.id; }); }

  /** The tools of a pass or of the Top group, in either of the forms the format allows. */
  function toolsOf(part) { return Array.isArray(part) ? part : part && Array.isArray(part.tools) ? part.tools : []; }

  /**
   * Reads a look. Passes and tools without an id get one that is the same every time: the ids
   * seed the grain, and the engine would make up new ones on each reading.
   */
  function read(text) {
    var data;
    try { data = JSON.parse(String(text)); } catch (e) { throw fail('it is not JSON (' + (e && e.message || e) + ')'); }
    if (data && data.look && !data.passes && !data.tools) data = data.look;   // a session file
    if (!data || typeof data !== 'object' || Array.isArray(data)) throw fail('a look is a JSON object with passes and tools');
    if (data.format !== undefined && !K.isKnownFormat(data.format)) throw fail('its format is “' + clip(data.format) + '”, not “' + K.FORMAT + '”');
    if (!Array.isArray(data.passes) && !Array.isArray(data.tools) && !data.top) throw fail('it has no passes or tools');

    var passes = Array.isArray(data.passes) && data.passes.length ? data.passes : [data];
    var tools = passes.reduce(function (list, p) { return list.concat(toolsOf(p)); }, []).concat(toolsOf(data.top));
    if (tools.length > MOST) throw fail('it has ' + tools.length + ' tools, and ' + MOST + ' is the most');
    var used = Object.create(null), notes = [];
    function name(list, prefix) {
      list.forEach(function (x) { if (x && typeof x.id === 'string' && x.id && !used[x.id]) used[x.id] = x; });
      var n = 1;
      list.forEach(function (x) {
        if (!x || typeof x !== 'object' || used[x.id] === x) return;
        while (used[prefix + n]) n++;
        x.id = prefix + n;
        used[x.id] = x;
      });
    }
    if (passes[0] !== data) name(passes, 'p');
    name(tools, 't');

    var known = 0;
    tools.forEach(function (t) {
      var def = t && LS.getTool(t.type);
      if (!def) return;
      known++;
      if (!t.params || typeof t.params !== 'object') return;
      // One of ChimeraFX's own tables can be given by its name alone.
      if (t.type === 'lut' && typeof t.params.lut === 'string') {
        var id = t.params.lut;
        t.params.lut = LS.lutLibrary.ref(id.toLowerCase().trim().replace(/[ _]+/g, '-'));
        if (!t.params.lut) notes.push('there is no table “' + clip(id) + '” (there are ' + ownTables().join(', ') + ')');
      }
      if (typeof def.upgrade === 'function') return;
      var keys = def.params.map(function (s) { return s.key; });
      Object.keys(t.params).forEach(function (k) {
        if (keys.indexOf(k) < 0) notes.push(t.type + ' has no setting “' + clip(k) + '” (it has ' + keys.join(', ') + ')');
      });
    });
    if (tools.length && !known) {
      throw fail('none of its tools exist (' + clip(tools.map(function (t) { return t && t.type; }).join(', ')) + '); the tools are ' +
        LS.listTools().map(function (d) { return d.type; }).join(', '));
    }
    var n = K.normalize(data);
    return { look: n.look, warnings: n.warnings.map(String).concat(notes) };
  }

  function line(look) {
    var parts = [];
    function add(t) {
      if (t.enabled === false) return;
      var def = LS.getTool(t.type), p = LS.params.normalize(def, t.params);
      if (def.isIdentity && def.isIdentity(p)) return;
      var s = K.toolSummary(t);
      parts.push(def.name + (s ? ' (' + s + ')' : ''));
    }
    look.passes.forEach(function (p) { if (p.enabled !== false && p.opacity > 0) p.tools.forEach(add); });
    look.top.tools.forEach(add);
    var text = parts.length ? parts.join(', ') : 'no change';
    if (look.passes.length > 1) text = look.passes.length + ' passes: ' + text;
    return look.strength < 1 ? text + ' at ' + Math.round(look.strength * 100) + '%' : text;
  }

  /** The look as ChimeraFX writes it (renamed, if a name is given), a line about it, and what was ignored. */
  EDIT.check = function (text, name) {
    var r = read(text);
    if (name) r.look.name = name;
    return JSON.stringify({ json: K.stringify(r.look, false), name: r.look.name, category: r.look.category, about: line(r.look), warnings: r.warnings });
  };

  /** Every tool and setting there is, for docs and for agents that write looks. */
  EDIT.tools = function () {
    return JSON.stringify(LS.listTools().map(function (d) {
      return {
        type: d.type, name: d.name, group: d.group, kind: d.kind, about: d.description, stages: d.stages,
        settings: d.params.map(function (s) {
          return { key: s.key, name: s.label, kind: s.type, min: s.min, max: s.max, def: s.default, options: s.type === 'lut' ? ownTables() : s.options && s.options.map(function (o) { return o.value; }), names: s.options && s.options.map(function (o) { return o.label; }), help: s.hint };
        })
      };
    }));
  };

  /** A .cube file as a look: one tool that holds the table. */
  EDIT.cube = function (text, name) {
    var cube = LS.lut.parseCube(text), title = name || cube.title || 'LUT';
    return K.stringify(K.normalize({
      format: K.FORMAT, version: K.VERSION, name: title,
      passes: [{ id: 'p1', name: 'Base', tools: [{ id: 't1', type: 'lut', stage: 'post', params: { lut: LS.lut.packCube(cube, { range: 'auto' }), strength: 1, name: title } }] }]
    }).look, false);
  };

  // The look being baked: the color functions of each table.
  var tables = [];

  /**
   * Takes a look apart: { name, strength, layers: [{ previous, blend, opacity, steps }], steps }.
   * Layers are composited first, then the last steps run on the result; a look with one plain
   * pass has only steps. A step is { table }, { flatten } or { tool, params, seed }.
   */
  EDIT.open = function (text) {
    var look = read(text).look, program = LS.compileLook(look, LS.makeContext(1920, 1080, { quality: 'final' }));
    tables = [];
    function steps(list) {
      return list.map(function (s) {
        if (s.kind === 'color') { tables.push(s.fns); return { table: tables.length - 1 }; }
        if (s.kind === 'flatten') return { flatten: s.strength };
        return { tool: s.def.type, params: s.params, seed: s.ctx.seed };
      });
    }
    var chain = program.kind === 'chain';
    var layers = chain ? [] : program.passes.map(function (p) { return { previous: p.input === 'previous', blend: p.blend, opacity: p.opacity, steps: steps(p.program.steps) }; });
    var last = steps(chain ? program.steps : program.tail.steps);
    return JSON.stringify({ name: look.name, strength: K.encodeStrength(look), layers: layers, steps: last, tables: tables.length });
  };

  /**
   * Slices [from, to) along blue of table `i`, as LS.lut.bake makes them, red fastest. In
   * slices, so several virtual machines can work on one table.
   */
  EDIT.bake = function (i, size, from, to) {
    var fns = tables[i], out = new Float32Array((to - from) * size * size * 3), axis = new Float64Array(size), c = new Float64Array(3), p = 0;
    for (var a = 0; a < size; a++) axis[a] = LS.lut.unshape(a / (size - 1));
    for (var b = from; b < to; b++) {
      for (var g = 0; g < size; g++) {
        for (var r = 0; r < size; r++) {
          c[0] = axis[r]; c[1] = axis[g]; c[2] = axis[b];
          for (var k = 0; k < fns.length; k++) fns[k](c);
          for (var ch = 0; ch < 3; ch++) { var v = c[ch]; out[p++] = v > 0 ? (v < LS.lut.XMAX ? v : LS.lut.XMAX) : 0; }
        }
      }
    }
    return out;
  };
})(globalThis);
