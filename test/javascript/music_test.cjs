const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const source = fs.readFileSync('app/assets/javascripts/music.js', 'utf8');
const tracks = Object.fromEntries(['calm', 'battle', 'tension', 'mystery', 'sad', 'victory'].map(mood => [mood, mood + '.mp3']));

async function harness({ blocked = false, settings = false, delay } = {}) {
  let wallTime = 1800000000000;
  let timer;
  const requests = [], contexts = [], events = {}, windowEvents = {};
  const prefs = { musicEnabled: true, volume: 35 };
  class Context {
    currentTime = 0;
    state = 'suspended';
    destination = {};
    sources = [];
    constructor() { contexts.push(this); }
    createGain() {
      const changes = [];
      return { connect() {}, disconnect() {}, changes, gain: {
        setTargetAtTime() {}, setValueAtTime: (...args) => changes.push(args),
        linearRampToValueAtTime: (...args) => changes.push(args)
      } };
    }
    createBufferSource() {
      const node = { connect() {}, disconnect() {}, start(at, offset) { this.offset = offset; }, stop() { this.stopped = true; } };
      this.sources.push(node);
      return node;
    }
    async decodeAudioData(bytes) { return { duration: bytes === 'victory.mp3' ? 16 : 120 }; }
    async resume() { if (blocked) throw Error('autoplay'); this.state = 'running'; }
    async suspend() { this.state = 'suspended'; }
    async close() { this.state = 'closed'; }
  }
  const document = {
    hidden: false,
    querySelector: () => settings ? null : { dataset: { musicTracks: JSON.stringify(tracks), musicMood: 'calm', musicGameId: '1' } },
    querySelectorAll: () => [],
    addEventListener(name, fn) { events[name] = fn; }
  };
  const window = {
    AudioContext: Context, RpiPreferences: { get: () => prefs },
    setInterval(fn) { timer = fn; return 1; }, clearInterval() { timer = null; },
    addEventListener(name, fn) { windowEvents[name] = fn; }
  };
  class Clock extends Date { static now() { return wallTime; } }
  vm.runInNewContext(source, { window, document, Date: Clock, async fetch(url) {
    requests.push(url);
    if (delay?.url === url) await delay.promise;
    return { ok: true, arrayBuffer: async () => url };
  } });
  const flush = () => new Promise(resolve => setImmediate(resolve));
  events.DOMContentLoaded();
  await flush();
  return { player: window.RpiMusic, contexts, requests, prefs, document, events, windowEvents, flush,
    async advance(seconds) {
      wallTime += seconds * 1000;
      for (const context of contexts) if (context.state === 'running') context.currentTime += seconds;
      timer?.(); await flush();
    },
    async scene(mood, extra = {}) {
      window.RpiMusic.setScene({ musicMood: mood, musicGameId: '1', ...extra });
      await flush();
    },
    iso: () => new Date(wallTime).toISOString(),
    async unlock() { blocked = false; events.pointerdown(); await flush(); }
  };
}
const layers = h => Array.from(h.player.inspect().layers);

test('loads only the active track, loops it, fades to a new one and cleans up old playback', async () => {
  const h = await harness();
  assert.deepEqual(h.requests, ['calm.mp3']);
  const context = h.contexts[0], calm = context.sources[0];
  assert.equal(calm.loop, true);
  await h.scene('battle');
  assert.deepEqual(layers(h), ['calm', 'battle']);
  assert.deepEqual(Array.from(h.player.layers[0].gain.changes.at(-1)), [0, 2.5]);
  assert.deepEqual(Array.from(h.player.layers[1].gain.changes.at(-1)), [1, 2.5]);
  await h.scene('sad');
  assert.equal(context.sources.length, 2);
  await h.advance(2.5);
  assert.equal(calm.stopped, true);
  assert.deepEqual(layers(h), ['battle', 'sad']);
  await h.advance(2.5);
  await h.scene('sad');
  assert.deepEqual(layers(h), ['sad']);
  assert.equal(context.sources.length, 3);
  assert.equal(h.contexts.length, 1);
});

test('late downloads do not play an obsolete mood', async () => {
  let resolve;
  const promise = new Promise(fn => { resolve = fn; });
  const h = await harness({ delay: { url: 'battle.mp3', promise } });
  await h.scene('battle');
  await h.scene('mystery');
  resolve();
  await h.flush();
  await h.advance(0.1);
  assert.deepEqual(layers(h), ['calm', 'mystery']);
});

test('victory starts at the server offset, plays once and expires despite repeated snapshots', async () => {
  const h = await harness();
  const changedAt = h.iso();
  await h.advance(3);
  await h.scene('victory', { musicChangedAt: changedAt });
  const fanfare = h.contexts[0].sources[1];
  assert.equal(fanfare.loop, false);
  assert.equal(fanfare.offset, 3);
  await h.advance(4);
  await h.scene('victory', { musicChangedAt: changedAt });
  assert.equal(h.contexts[0].sources.length, 2);
  await h.advance(9);
  assert.equal(h.player.inspect().mood, 'calm');
  await h.advance(2.5);
  assert.deepEqual(layers(h), ['calm']);
});

test('blocked autoplay, mute, visibility and page exit keep playback under user control', async () => {
  const h = await harness({ blocked: true });
  assert.deepEqual(h.requests, []);
  await h.unlock();
  h.prefs.volume = 0;
  h.events['rpi:preferences']();
  await h.scene('tension');
  assert.deepEqual(h.requests, ['calm.mp3']);
  assert.equal(h.contexts[0].state, 'suspended');
  h.prefs.volume = 35;
  h.document.hidden = true;
  h.events.visibilitychange();
  assert.deepEqual(h.requests, ['calm.mp3']);
  h.document.hidden = false;
  h.events.visibilitychange();
  await h.flush();
  assert.deepEqual(layers(h), ['calm', 'tension']);
  h.windowEvents.pagehide();
  assert.equal(h.player.inspect().contextState, 'closed');
  assert.ok(h.contexts[0].sources.every(source => source.stopped));
  h.windowEvents.pageshow({ persisted: true });
  await h.flush();
  assert.deepEqual(layers(h), ['tension']);
  await h.scene('calm', { musicEnded: 'true' });
  assert.equal(h.player.inspect().contextState, 'closed');
  assert.equal((await harness({ settings: true })).contexts.length, 0);
});
