// Runs every world through everything that can happen to a session and checks what gets drawn.
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

const source = readFileSync(new URL("../Resources/scenes.js", import.meta.url), "utf8");
const load = () => new Function(source + "\nreturn { Scenes, trips, camp, stretch, OP };")();
const args = { 1: 0, 2: 2, 3: 2, 4: 4, 5: 6, 6: 5, 7: 7, 8: 5, 9: 0, 10: 4, 11: 6, 12: 12, 13: 12, 14: 0, 15: 0, 16: 0, 17: 2, 18: 1, 19: 2, 20: 8, 21: 4 };

// Every number is real, every operation is known, every save is undone, and the drawing fits the buffer.
function checkDrawing(S, id, what) {
  const n = S.draw(id), ink = S.ink;
  assert.ok(n > 100, `${what}: nothing drawn`);
  assert.ok(n < ink.length * 0.8, `${what}: ${n} numbers is too close to the limit`);
  let depth = 0, i = 0;
  while (i < n) {
    const op = ink[i], k = args[op];
    assert.ok(k !== undefined, `${what}: unknown operation ${op}`);
    for (let j = 1; j <= k; j++) assert.ok(Number.isFinite(ink[i + j]), `${what}: operation ${op} has a bad number`);
    if (op === 15) depth++;
    if (op === 16) assert.ok(--depth >= 0, `${what}: restore without save`);
    i += k + 1;
  }
  assert.equal(depth, 0, `${what}: save without restore`);
}

const { Scenes: { gears }, stretch } = load();
assert.deepEqual(stretch(0, 5), { start: 0, n: 5 });
assert.deepEqual(stretch(4, 7), { start: 4, n: 3 });
assert.deepEqual(stretch(10, 10), { start: 5, n: 5 });
for (let total = 1; total <= 40; total++) for (let done = 0; done <= total; done++) {
  const { start, n } = stretch(done, total);
  assert.ok(n >= 1 && n <= 6 && done >= start && done <= start + n, `stretch ${done} of ${total}`);
}

for (const gear of gears) {
  for (const total of [0, 1, 4, 11]) {
    const { Scenes: S, trips } = load(), trip = () => trips.get("a");
    const run = (seconds, s, what) => {
      for (let f = 0; f < seconds * 30; f++) {
        if (f % 30 === 0) S.sync([{ id: "a", gear, total, ...s }], []);
        S.tick(1 / 30); checkDrawing(S, "a", `${gear} ${total} ${what}`);
        const x = S.x("a"); assert.ok(x > -10 && x < 310, `${gear} ${what}: off the picture at ${x}`);
      }
    };
    run(2, { done: 0, state: "work" }, "starts");
    for (let done = 0; done < total; done++) {
      run(1.5, { done, state: "ask" }, "asks");
      assert.ok(trip().trouble);
      S.mood("a", done % 2 ? "deny" : "allow");
      S.answer("a", done % 2 ? "deny" : "allow"); S.mood("a", null);   // the pointer leaves as the button goes
      S.sync([{ id: "a", gear, total, done, state: "work" }], []);
      assert.equal(trip().mode, done % 2 ? "sulk" : "cheer");
      run(3, { done, state: "work" }, "answered");
      assert.ok(!trip().trouble);
      run(4, { done: done + 1, state: "work" }, "moves on");
      assert.equal(trip().start + trip().done, done + 1, `${gear}: step ${done + 1} of ${total}`);
    }
    run(2, { done: total, state: "ask" }, "asks at the end");
    assert.ok(trip().trouble);
    run(5, { done: total, state: "work" }, "answered at the end");
    if (total) assert.equal(trip().start + trip().done, total);
    run(130, { done: 0, state: "ask" }, "left waiting");
    assert.equal(trip().mode, "wait");
    run(3, { done: 0, state: "still" }, "rests");
    const before = trip().t; run(1, { done: 0, state: "still" }, "rests"); assert.equal(trip().t, before);
    run(40, { done: 0, state: "work" }, "carries on");
  }
}

// Camp: the first lot are sitting down, a new one walks in, more than seven fit by leaving the rest out.
const { Scenes: S, camp } = load(), idle = n => Array.from({ length: n }, (_, i) => ({ id: "s" + i, gear: gears[i % gears.length] }));
S.sync([{ id: "a", gear: "sea", done: 1, total: 4, state: "work" }], idle(2)); S.draw("a"); checkDrawing(S, null, "before the first tick");
S.tick(0.03); assert.ok(camp.who.every(w => w.wx === w.r.x));
S.sync([], idle(3)); assert.equal(camp.who[2].wx, 312);
for (const n of [12, 4, 0, 1]) { S.sync([], idle(n)); for (let f = 0; f < 900; f++) { S.tick(1 / 30); checkDrawing(S, null, `camp ${n}`); } assert.equal(camp.who.length, Math.min(n, 7)); }
S.lookout("sea"); S.tick(0.03);
for (let f = 0; f < 90; f++) { S.tick(1 / 30); checkDrawing(S, "lookout", "lookout"); }
S.lookout(null); assert.equal(S.draw("lookout"), 0);
console.log("Scenes: all checks passed");
