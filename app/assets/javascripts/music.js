"use strict";

const MUSIC_LABELS = {
  calm: "Спокойствие", battle: "Сражение", tension: "Напряжение",
  mystery: "Тайна / магия", sad: "Грусть / трагедия", victory: "Победа / триумф"
};
const FADE_SECONDS = 2.5;
const VICTORY_SECONDS = 16;
const MusicAudioContext = window.AudioContext || window.webkitAudioContext;

class MusicPlayer {
  constructor(game) {
    this.tracks = JSON.parse(game?.dataset.musicTracks || "{}");
    this.buffers = new Map();
    this.layers = [];
    this.scene = { mood: "calm", gameId: "guest", changedAt: 0 };
    this.masterVolume = 0;
    this.contextsCreated = 0;
    this.layersCreated = 0;
  }

  setScene(data) {
    const mood = Object.hasOwn(this.tracks, data.musicMood) ? data.musicMood : this.scene.mood;
    const gameId = data.musicGameId || "guest";
    const sameVictory = this.scene.mood === "victory" && this.scene.gameId === gameId;
    const changedAt = Date.parse(data.musicChangedAt) ||
      (mood === "victory" ? (sameVictory ? this.scene.changedAt : Date.now()) : 0);
    this.scene = { mood, gameId, changedAt, ended: data.musicEnded === "true" };
    if (this.scene.ended) this.close();
    else this.sync();
  }

  get target() {
    const { mood, gameId, changedAt } = this.scene;
    const expired = mood === "victory" && this.victoryOffset >= VICTORY_SECONDS;
    const track = expired ? "calm" : mood;
    return { track, key: JSON.stringify([gameId, track, track === "victory" ? changedAt : 0]) };
  }

  get victoryOffset() {
    return Math.max(0, (Date.now() - this.scene.changedAt) / 1000);
  }

  get canPlay() {
    const { musicEnabled, volume } = window.RpiPreferences.get();
    return !!MusicAudioContext && !!this.tracks.calm && musicEnabled && volume > 0 &&
      !document.hidden && !this.scene.ended && !this.disposed;
  }

  async sync() {
    this.failedTrack = null;
    this.masterVolume = window.RpiPreferences.get().volume / 100 * 0.4;
    this.refresh();
    if (!this.canPlay) {
      this.stopTimer();
      if (this.context?.state === "running") await this.context.suspend().catch(() => {});
      return;
    }

    try {
      if (!this.context) {
        this.context = new MusicAudioContext();
        this.master = this.context.createGain();
        this.master.gain.value = this.masterVolume;
        this.master.connect(this.context.destination);
        this.contextsCreated++;
      }
      const context = this.context;
      this.master.gain.setTargetAtTime(this.masterVolume, context.currentTime, 0.06);
      if (context.state !== "running") await context.resume();
      if (this.context !== context || !this.canPlay || context.state !== "running") return;
      if (!this.timer) this.timer = window.setInterval(() => this.tick(), 100);
      this.tick();
    } catch (_) {
      this.refresh();
    }
  }

  load(track, context) {
    if (!this.buffers.has(track)) {
      if (this.buffers.size >= 2) this.buffers.delete(this.buffers.keys().next().value);
      const buffer = fetch(this.tracks[track]).then(response => {
        if (!response.ok) throw new Error("Music download failed");
        return response.arrayBuffer();
      }).then(bytes => context.decodeAudioData(bytes));
      this.buffers.set(track, buffer);
      buffer.catch(() => {
        if (this.buffers.get(track) === buffer) this.buffers.delete(track);
      });
    }
    return this.buffers.get(track);
  }

  async tick() {
    const context = this.context;
    if (!this.canPlay || context?.state !== "running") return;
    if (this.layers.length === 2) {
      if (context.currentTime < this.fadeEnds) return;
      this.remove(this.layers.shift());
    }

    const { track, key } = this.target;
    if (this.loading || this.layers[0]?.key === key || this.failedTrack === track) return;
    const request = this.load(track, context);
    this.loading = request;
    try {
      const buffer = await request;
      if (context !== this.context || !this.canPlay || context.state !== "running" || this.target.key !== key) return;
      const offset = track === "victory" ? this.victoryOffset : 0;
      if (offset >= buffer.duration) return;
      this.play({ track, key, buffer, offset });
      this.refresh();
    } catch (_) {
      if (context === this.context) {
        this.failedTrack = track;
        this.refresh();
      }
    } finally {
      if (this.loading === request) this.loading = null;
    }
  }

  play({ track, key, buffer, offset }) {
    const context = this.context, now = context.currentTime;
    const previous = this.layers[0], source = context.createBufferSource(), gain = context.createGain();
    source.buffer = buffer;
    source.loop = track !== "victory";
    source.connect(gain);
    gain.connect(this.master);
    gain.gain.setValueAtTime(previous ? 0 : 1, now);
    if (previous) {
      this.fadeEnds = now + FADE_SECONDS;
      previous.gain.gain.linearRampToValueAtTime(0, this.fadeEnds);
      gain.gain.linearRampToValueAtTime(1, this.fadeEnds);
    }
    source.start(now, offset);
    this.layers.push({ track, key, source, gain });
    this.layersCreated++;
  }

  remove({ source, gain }) {
    source.stop();
    source.disconnect();
    gain.disconnect();
  }

  stopTimer() {
    window.clearInterval(this.timer);
    this.timer = null;
  }

  close() {
    this.stopTimer();
    this.layers.forEach(layer => this.remove(layer));
    this.layers = [];
    this.loading = null;
    this.buffers.clear();
    if (this.context) this.context.close().catch(() => {});
    this.context = null;
  }

  refresh() {
    const { musicEnabled, volume } = window.RpiPreferences.get();
    const status = !MusicAudioContext ? "Этот браузер не поддерживает воспроизведение музыки." :
      !musicEnabled ? "Музыка выключена." : volume === 0 ? "Громкость установлена на 0%." :
      this.failedTrack === this.target.track ? "Не удалось загрузить музыку." :
      this.layers.length ? "Сейчас играет: " + MUSIC_LABELS[this.layers.at(-1).track] :
      this.tracks.calm && !this.scene.ended ? "Для запуска музыки нажмите на игровой экран." : "";
    document.querySelectorAll("[data-music-toggle]").forEach(button => {
      button.setAttribute("aria-pressed", String(musicEnabled));
      button.textContent = musicEnabled ? "Выключить музыку" : "Включить музыку";
      button.disabled = !MusicAudioContext;
    });
    document.querySelectorAll("[data-music-status]").forEach(node => { node.textContent = status; });
  }

  inspect() {
    return {
      mood: this.target.track, sceneMood: this.scene.mood,
      contextState: this.context?.state || "closed",
      contextsCreated: this.contextsCreated, layersCreated: this.layersCreated,
      layers: this.layers.map(layer => layer.track), nodes: this.layers.length,
      fading: this.layers.length === 2, masterVolume: this.masterVolume
    };
  }
}

function initializeMusic() {
  const game = document.querySelector("[data-game]");
  const player = new MusicPlayer(game);
  window.RpiMusic = player;
  document.querySelectorAll("[data-music-toggle]").forEach(button => {
    button.addEventListener("click", () => {
      window.RpiPreferences.update({ musicEnabled: !window.RpiPreferences.get().musicEnabled });
    });
  });
  document.addEventListener("rpi:preferences", () => player.sync());
  document.addEventListener("visibilitychange", () => player.sync());
  window.addEventListener("pagehide", () => { player.disposed = true; player.close(); });
  window.addEventListener("pageshow", event => {
    if (event.persisted) { player.disposed = false; player.sync(); }
  });
  if (game) {
    player.setScene(game.dataset);
    document.addEventListener("pointerdown", () => player.sync());
    document.addEventListener("keydown", () => player.sync());
  } else {
    player.refresh();
  }
}

document.addEventListener("DOMContentLoaded", initializeMusic);
