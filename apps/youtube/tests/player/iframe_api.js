// Stand-in for YouTube's IFrame API: the same calls and events, over postMessage to embed.html on another site.
(() => {
  const States = { UNSTARTED: -1, ENDED: 0, PLAYING: 1, PAUSED: 2, BUFFERING: 3, CUED: 5 };
  class Player {
    constructor(place, o) {
      const f = (this.f = document.createElement("iframe"));
      f.allow = "autoplay; encrypted-media; fullscreen";
      f.src = `https://www.youtube.com/embed/${o.videoId}?${new URLSearchParams(o.playerVars)}`;
      place.replaceWith(f);
      this.info = { state: -1, t: 0, d: 0 };
      this.on = (e) => {
        if (e.source !== f.contentWindow) return;
        const m = e.data;
        if (m.info) this.info = m.info;
        if (m.ready) o.events.onReady({ target: this });
        if (m.state !== undefined) o.events.onStateChange({ target: this, data: m.state });
        if (m.quality) o.events.onPlaybackQualityChange({ target: this, data: m.quality });
        if (m.error) o.events.onError({ target: this, data: m.error });
      };
      addEventListener("message", this.on);
    }
    call(name, ...args) { this.f.contentWindow?.postMessage({ name, args }, "*"); }
    playVideo() { this.call("play"); }
    pauseVideo() { this.call("pause"); }
    seekTo(t) { this.info.t = t; this.call("seek", t); }
    setPlaybackRate(r) { this.call("rate", r); }
    getPlayerState() { return this.info.state; }
    getCurrentTime() { return this.info.t; }
    getDuration() { return this.info.d; }
    destroy() { removeEventListener("message", this.on); this.f.remove(); }
  }
  window.YT = { Player, PlayerState: States };
  setTimeout(() => window.onYouTubeIframeAPIReady(), 0);
})();
