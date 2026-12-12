{{flutter_js}}
{{flutter_build_config}}

(() => {
  const startup = window.jmsStartup;
  if (!startup || !startup.begin()) return;
  // Filled from the actual main.dart.js bytes by the Web-only build step.
  const assetVersion = '__JMS_MAIN_CONTENT_SHA256__';
  const serviceWorkerVersion = {{flutter_service_worker_version}};
  const versioned = /^[a-f0-9]{64}$/.test(assetVersion);
  // flutter run has no service worker; release output must be finalized first.
  if (serviceWorkerVersion != null && !versioned) { startup.fail(); return; }
  if (versioned) {
    for (const build of _flutter.buildConfig.builds) {
      if (build.mainJsPath) {
        const entrypoint = new URL(build.mainJsPath, document.baseURI);
        entrypoint.searchParams.set('v', assetVersion);
        build.mainJsPath = entrypoint.toString();
      }
    }
  }
  // Flutter 3.50 generates a worker that unregisters itself and reloads its
  // clients. Only migrate an older JMS worker, never reinstall on every visit.
  window.addEventListener('flutter-first-frame', () => {
    if (!versioned || serviceWorkerVersion == null || !('serviceWorker' in navigator)) return;
    const register = () => {
      const url = new URL('flutter_service_worker.js', document.baseURI);
      const current = navigator.serviceWorker.controller?.scriptURL;
      if (!current || new URL(current).pathname !== url.pathname) return;
      url.searchParams.set('v', String(serviceWorkerVersion));
      if (current === url.href) return;
      try {
        navigator.serviceWorker.register(url.toString(), {updateViaCache: 'none'})
          .catch(() => console.warn('JMS offline cache update could not finish.'));
      } catch (_) { console.warn('JMS offline cache update could not finish.'); }
    };
    if ('requestIdleCallback' in window) window.requestIdleCallback(register, {timeout: 1000});
    else setTimeout(register, 0);
  }, {once: true});
  let engineStarted = false;
  try {
    Promise.resolve(_flutter.loader.load({
      onEntrypointLoaded: async (initializer) => {
        if (engineStarted) return;
        engineStarted = true;
        startup.stage();
        try {
          const runner = await initializer.initializeEngine();
          await runner.runApp();
        } catch (_) { startup.fail(); }
      }
    })).catch(startup.fail);
  } catch (_) { startup.fail(); }
})();
