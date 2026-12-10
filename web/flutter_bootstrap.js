{{flutter_js}}
{{flutter_build_config}}

function showFlutterLoadError(error) {
  console.error('Flutter application failed to start:', error);
  var message = document.getElementById('app-loading-error');
  if (message) message.hidden = false;
}

_flutter.loader.load({
  serviceWorkerSettings: {
    serviceWorkerVersion: {{flutter_service_worker_version}}
  },
  onEntrypointLoaded: function (engineInitializer) {
    engineInitializer.initializeEngine()
      .then(function (appRunner) {
        return appRunner.runApp();
      })
      .then(function () {
        window.rczFlutterStarted = true;
        var loading = document.getElementById('app-loading');
        if (loading) loading.remove();
      })
      .catch(showFlutterLoadError);
  }
});
