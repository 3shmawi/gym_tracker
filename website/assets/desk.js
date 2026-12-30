// The download page (desk.html): fills the button with the newest version.
// Without JS, or when GitHub doesn't answer, the button opens the release list.
document.addEventListener('DOMContentLoaded', function () {
  'use strict';
  var button = document.getElementById('desk-download');
  var info = document.getElementById('desk-info');
  var failed = document.getElementById('desk-failed');

  function fail() {
    info.hidden = true;
    failed.hidden = false;
  }

  fetch('https://api.github.com/repos/3shmawi/gym_tracker/releases?per_page=60', {
    credentials: 'omit',
    referrerPolicy: 'no-referrer'
  }).then(function (answer) {
    if (!answer.ok) throw new Error('http');
    return answer.json();
  }).then(function (list) {
    var release = window.AzmDeskRelease.newest(list);
    if (!release) return fail();
    button.href = release.url;
    var text = 'v' + release.version;
    if (release.size) text += ' · ' + (release.size / 1048576).toFixed(1) + ' MB';
    if (release.date) text += ' · ' + release.date;
    info.textContent = text;
  }).catch(fail);
});
