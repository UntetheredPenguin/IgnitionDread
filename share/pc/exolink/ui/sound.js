// The game's sound: 48 kHz stereo; about 40 ms are kept ready, more than 120 ms are cut
class Game extends AudioWorkletProcessor {
  constructor() { super(); this.b = new Float32Array(96000); this.r = 0; this.w = 0; this.on = false;
    this.port.onmessage = e => { const s = new Int16Array(e.data), n = this.b.length; for (let i = 0; i < s.length; i++) this.b[(this.w + i) % n] = s[i] / 32768; this.w += s.length;
      if (this.w - this.r > 11520) this.r = this.w - 3840; }; }
  process(_, out) { const [l, r] = out[0], n = this.b.length; let have = (this.w - this.r) / 2;
    if (!this.on && have >= 1920) this.on = true;
    for (let i = 0; i < l.length; i++) { if (this.on && have > 0) { l[i] = this.b[this.r % n]; r[i] = this.b[(this.r + 1) % n]; this.r += 2; have--; } else { this.on = false; l[i] = r[i] = 0; } }
    return true; }
}
registerProcessor('game', Game);
