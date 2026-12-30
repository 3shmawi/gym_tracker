// Picks the newest Azm Desk installer from GitHub's public release list.
// No DOM here, so it is tested with plain Node (test/website/desk_release.test.js).
(function (root) {
  'use strict';

  var DOWNLOADS = 'https://github.com/3shmawi/gym_tracker/releases/download/';

  // Versions never offered here. When a release is blocked (Actions -> Desk
  // control), add it, e.g. ['0.20.0']: GitHub's list doesn't know about it.
  var SKIP = [];

  function parts(tag) {
    var m = /^desk-v(\d{1,6})\.(\d{1,6})\.(\d{1,6})$/.exec(String(tag));
    return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null;
  }

  function newer(a, b) {
    for (var i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] > b[i];
    return false;
  }

  // {version, url, size, date} or null. The address is built here, never taken
  // from the answer.
  function newest(list, skip) {
    var blocked = skip || SKIP;
    var best = null;
    if (!Array.isArray(list)) return null;
    list.forEach(function (release) {
      if (!release || release.draft !== false || !Array.isArray(release.assets)) return;
      var v = parts(release.tag_name);
      if (!v || (best && !newer(v, best.parts))) return;
      var version = v.join('.');
      if (blocked.indexOf(version) !== -1) return;
      var name = 'azm-desk_' + version + '_x64-setup.exe';
      var file = release.assets.filter(function (a) { return a && a.name === name; })[0];
      if (!file) return;
      var day = /^\d{4}-\d{2}-\d{2}/.exec(String(release.published_at));
      best = {
        parts: v,
        version: version,
        url: DOWNLOADS + 'desk-v' + version + '/' + name,
        size: typeof file.size === 'number' && file.size > 0 ? file.size : null,
        date: day ? day[0] : null
      };
    });
    if (!best) return null;
    return { version: best.version, url: best.url, size: best.size, date: best.date };
  }

  var api = { newest: newest };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.AzmDeskRelease = api;
})(typeof self !== 'undefined' ? self : this);
