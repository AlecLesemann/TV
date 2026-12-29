// Runs in the page, only on sites with lightCodecs and only on PCs that decode H.264 better than VP9 and AV1 (see
// background.js). Answering "not supported" for the heavier codecs makes the site send H.264, which older graphics
// chips play in hardware. It is never used for protected services.
(() => {
  "use strict";
  const heavy = (type) => /vp0?9|av01/i.test(String(type));
  const isTypeSupported = MediaSource.isTypeSupported.bind(MediaSource);
  MediaSource.isTypeSupported = (type) => !heavy(type) && isTypeSupported(type);
  const canPlayType = HTMLMediaElement.prototype.canPlayType;
  HTMLMediaElement.prototype.canPlayType = function (type) {
    return heavy(type) ? "" : canPlayType.call(this, type);
  };
  const capabilities = navigator.mediaCapabilities;
  const decodingInfo = capabilities.decodingInfo.bind(capabilities);
  capabilities.decodingInfo = async (config) => {
    const info = await decodingInfo(config);
    return heavy(config && config.video && config.video.contentType) ? { ...info, supported: false, smooth: false, powerEfficient: false } : info;
  };
})();
