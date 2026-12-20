# DeskBridge interactive prototype

This folder contains the runnable HTML, CSS, JavaScript, and local image assets for the approved DeskBridge prototype. It uses synthetic device IDs and history entries, has no credentials or private local data, and makes no network requests. Appearance and device edits are stored in the current browser's local storage.

## Preview on macOS

Open `index.html` in a current browser. The prototype and its images are referenced with relative paths, so the preview works offline. If the browser restricts storage when opening a `file://` page, run a local server from this folder instead:

```sh
python3 -m http.server 8000
```

Then open `http://localhost:8000` in the browser. Stop the server with Control-C when finished.
