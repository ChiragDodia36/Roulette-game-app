{{flutter_js}}
{{flutter_build_config}}

// No serviceWorkerSettings on purpose: sw.js (registered in index.html) owns the
// scope, and Flutter's own worker would replace it.
_flutter.loader.load({
  onEntrypointLoaded: async function (engineInitializer) {
    const appRunner = await engineInitializer.initializeEngine();
    await appRunner.runApp();
  },
});
