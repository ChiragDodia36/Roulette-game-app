// Remove the boot screen once Flutter has drawn its first frame.
window.addEventListener('flutter-first-frame', function () {
  var boot = document.getElementById('boot');
  if (!boot) return;
  boot.style.opacity = '0';
  setTimeout(function () { boot.remove(); }, 300);
});

// Offline launch: sw.js keeps a copy of the app shell (Flutter's own worker is off).
if ('serviceWorker' in navigator) {
  window.addEventListener('load', function () {
    navigator.serviceWorker.register('sw.js').catch(function () {});
  });
}
