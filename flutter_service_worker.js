'use strict';
const MANIFEST = 'flutter-app-manifest';
const TEMP = 'flutter-temp-cache';
const CACHE_NAME = 'flutter-app-cache';

const RESOURCES = {"version.json": "57bae21a450cad4288aa83b8b4da4eb8",
"assets/shaders/ink_sparkle.frag": "ecc85a2e95f5e9f53123dcaf8cb9b6ce",
"assets/assets/bake_intro.gif": "f083e9c7bfafaa6f033fc4b17e9aa1e3",
"assets/assets/cars/image_dad030e3.jpg": "65ad5d7ef8b12738d7427c32cd5b3314",
"assets/assets/cars/image_2a074b91.jpg": "2b87190d62945d5f52d29b9d0cb4789d",
"assets/assets/cars/image_956f3779.jpg": "3747ab42f2a09ec3db524ef9d81a3834",
"assets/assets/cars/image_284dbedc.jpg": "3a2779dfcd13a813059d5729435593e3",
"assets/assets/cars/minivan.png": "0144be0653cea9e3bec595d602c0498c",
"assets/assets/cars/image_1e1f99f5%2520(1).jpg": "0144be0653cea9e3bec595d602c0498c",
"assets/assets/cars/image_6681a04f.jpg": "6b67af2ddda6cff06b93f30f8582bd3f",
"assets/assets/cars/business.png": "65ad5d7ef8b12738d7427c32cd5b3314",
"assets/assets/cars/cargo.png": "2b87190d62945d5f52d29b9d0cb4789d",
"assets/assets/cars/tire.png": "e9d1e111c58bc3ffccb1f901e33f1800",
"assets/assets/cars/tow.png": "3747ab42f2a09ec3db524ef9d81a3834",
"assets/assets/cars/image_a935468f%2520(1).jpg": "fd100680986a48cf23a7c8fa7198932a",
"assets/assets/cars/comfort.png": "3a2779dfcd13a813059d5729435593e3",
"assets/assets/cars/image_1e1f99f5.jpg": "0144be0653cea9e3bec595d602c0498c",
"assets/assets/cars/intercity.png": "92de60dcc488dae7b826d75ad0d84092",
"assets/assets/cars/delivery.png": "337e17b941f2913e2325e206cfed326a",
"assets/assets/cars/econom.png": "fd100680986a48cf23a7c8fa7198932a",
"assets/assets/cars/image_2458178c.jpg": "337e17b941f2913e2325e206cfed326a",
"assets/fonts/MaterialIcons-Regular.otf": "9910d030fb4688ebd02059b0343add92",
"assets/AssetManifest.bin.json": "d3cc4434f23fd524cc3d6a391178fb4a",
"assets/packages/flutter_map/lib/assets/flutter_map_logo.png": "208d63cc917af9713fc9572bd5c09362",
"assets/FontManifest.json": "7b2a36307916a9721811788013e65289",
"assets/AssetManifest.bin": "844a4484167971ae02ead644f9188b0c",
"assets/NOTICES": "9c50d3e51dc32d878b4ca8e239f5d6f9",
"assets/AssetManifest.json": "864c5a363252a82ab6e376adac33959b",
"flutter.js": "76f08d47ff9f5715220992f993002504",
"main.dart.js": "c3963b426511288f37eea19b181bc82e",
"index.html": "c3f55939ac61c7c201106b039731a267",
"/": "c3f55939ac61c7c201106b039731a267",
"icons/apple-touch-icon.png": "cbdd8be11d30967845724a1cd6262ba3",
"icons/Icon-192.png": "2377b78c568f646f539b22e3a76eee12",
"icons/favicon-32.png": "506ab49fe225639745250c2305a35b6c",
"icons/Icon-512.png": "b891852e417c249f830638575abd7c6c",
"passenger_icon.png": "0958ca990a2d53fd97bbba1c202de01d",
"flutter_bootstrap.js": "8eb4c58b2bddacafbc7d79334be54f0c",
"canvaskit/skwasm_st.js.symbols": "c7e7aac7cd8b612defd62b43e3050bdd",
"canvaskit/skwasm_st.wasm": "56c3973560dfcbf28ce47cebe40f3206",
"canvaskit/canvaskit.js.symbols": "68eb703b9a609baef8ee0e413b442f33",
"canvaskit/canvaskit.wasm": "efeeba7dcc952dae57870d4df3111fad",
"canvaskit/skwasm.js.symbols": "80806576fa1056b43dd6d0b445b4b6f7",
"canvaskit/skwasm_st.js": "d1326ceef381ad382ab492ba5d96f04d",
"canvaskit/skwasm.wasm": "f0dfd99007f989368db17c9abeed5a49",
"canvaskit/skwasm.js": "f2ad9363618c5f62e813740099a80e63",
"canvaskit/chromium/canvaskit.js.symbols": "5a23598a2a8efd18ec3b60de5d28af8f",
"canvaskit/chromium/canvaskit.wasm": "64a386c87532ae52ae041d18a32a3635",
"canvaskit/chromium/canvaskit.js": "34beda9f39eb7d992d46125ca868dc61",
"canvaskit/canvaskit.js": "86e461cf471c1640fd2b461ece4589df",
"manifest.json": "0de4b54f75be8409070e4d02c6507f14"};
// The application shell files that are downloaded before a service worker can
// start.
const CORE = ["main.dart.js",
"index.html",
"flutter_bootstrap.js",
"assets/AssetManifest.bin.json",
"assets/FontManifest.json"];

// During install, the TEMP cache is populated with the application shell files.
self.addEventListener("install", (event) => {
  self.skipWaiting();
  return event.waitUntil(
    caches.open(TEMP).then((cache) => {
      return cache.addAll(
        CORE.map((value) => new Request(value, {'cache': 'reload'})));
    })
  );
});
// During activate, the cache is populated with the temp files downloaded in
// install. If this service worker is upgrading from one with a saved
// MANIFEST, then use this to retain unchanged resource files.
self.addEventListener("activate", function(event) {
  return event.waitUntil(async function() {
    try {
      var contentCache = await caches.open(CACHE_NAME);
      var tempCache = await caches.open(TEMP);
      var manifestCache = await caches.open(MANIFEST);
      var manifest = await manifestCache.match('manifest');
      // When there is no prior manifest, clear the entire cache.
      if (!manifest) {
        await caches.delete(CACHE_NAME);
        contentCache = await caches.open(CACHE_NAME);
        for (var request of await tempCache.keys()) {
          var response = await tempCache.match(request);
          await contentCache.put(request, response);
        }
        await caches.delete(TEMP);
        // Save the manifest to make future upgrades efficient.
        await manifestCache.put('manifest', new Response(JSON.stringify(RESOURCES)));
        // Claim client to enable caching on first launch
        self.clients.claim();
        return;
      }
      var oldManifest = await manifest.json();
      var origin = self.location.origin;
      for (var request of await contentCache.keys()) {
        var key = request.url.substring(origin.length + 1);
        if (key == "") {
          key = "/";
        }
        // If a resource from the old manifest is not in the new cache, or if
        // the MD5 sum has changed, delete it. Otherwise the resource is left
        // in the cache and can be reused by the new service worker.
        if (!RESOURCES[key] || RESOURCES[key] != oldManifest[key]) {
          await contentCache.delete(request);
        }
      }
      // Populate the cache with the app shell TEMP files, potentially overwriting
      // cache files preserved above.
      for (var request of await tempCache.keys()) {
        var response = await tempCache.match(request);
        await contentCache.put(request, response);
      }
      await caches.delete(TEMP);
      // Save the manifest to make future upgrades efficient.
      await manifestCache.put('manifest', new Response(JSON.stringify(RESOURCES)));
      // Claim client to enable caching on first launch
      self.clients.claim();
      return;
    } catch (err) {
      // On an unhandled exception the state of the cache cannot be guaranteed.
      console.error('Failed to upgrade service worker: ' + err);
      await caches.delete(CACHE_NAME);
      await caches.delete(TEMP);
      await caches.delete(MANIFEST);
    }
  }());
});
// The fetch handler redirects requests for RESOURCE files to the service
// worker cache.
self.addEventListener("fetch", (event) => {
  if (event.request.method !== 'GET') {
    return;
  }
  var origin = self.location.origin;
  var key = event.request.url.substring(origin.length + 1);
  // Redirect URLs to the index.html
  if (key.indexOf('?v=') != -1) {
    key = key.split('?v=')[0];
  }
  if (event.request.url == origin || event.request.url.startsWith(origin + '/#') || key == '') {
    key = '/';
  }
  // If the URL is not the RESOURCE list then return to signal that the
  // browser should take over.
  if (!RESOURCES[key]) {
    return;
  }
  // If the URL is the index.html, perform an online-first request.
  if (key == '/') {
    return onlineFirst(event);
  }
  event.respondWith(caches.open(CACHE_NAME)
    .then((cache) =>  {
      return cache.match(event.request).then((response) => {
        // Either respond with the cached resource, or perform a fetch and
        // lazily populate the cache only if the resource was successfully fetched.
        return response || fetch(event.request).then((response) => {
          if (response && Boolean(response.ok)) {
            cache.put(event.request, response.clone());
          }
          return response;
        });
      })
    })
  );
});
self.addEventListener('message', (event) => {
  // SkipWaiting can be used to immediately activate a waiting service worker.
  // This will also require a page refresh triggered by the main worker.
  if (event.data === 'skipWaiting') {
    self.skipWaiting();
    return;
  }
  if (event.data === 'downloadOffline') {
    downloadOffline();
    return;
  }
});
// Download offline will check the RESOURCES for all files not in the cache
// and populate them.
async function downloadOffline() {
  var resources = [];
  var contentCache = await caches.open(CACHE_NAME);
  var currentContent = {};
  for (var request of await contentCache.keys()) {
    var key = request.url.substring(origin.length + 1);
    if (key == "") {
      key = "/";
    }
    currentContent[key] = true;
  }
  for (var resourceKey of Object.keys(RESOURCES)) {
    if (!currentContent[resourceKey]) {
      resources.push(resourceKey);
    }
  }
  return contentCache.addAll(resources);
}
// Attempt to download the resource online before falling back to
// the offline cache.
function onlineFirst(event) {
  return event.respondWith(
    fetch(event.request).then((response) => {
      return caches.open(CACHE_NAME).then((cache) => {
        cache.put(event.request, response.clone());
        return response;
      });
    }).catch((error) => {
      return caches.open(CACHE_NAME).then((cache) => {
        return cache.match(event.request).then((response) => {
          if (response != null) {
            return response;
          }
          throw error;
        });
      });
    })
  );
}
