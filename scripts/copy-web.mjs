// Copies the website files into www/, which Capacitor bundles into the iPhone app.
// The website itself stays at the repository root so GitHub Pages keeps serving it.
import { cpSync, mkdirSync, rmSync } from 'node:fs';
const files = ['index.html', 'courses.json', 'manifest.webmanifest', 'icon-192.png', 'icon-512.png', 'apple-touch-icon.png'];
rmSync('www', { recursive: true, force: true });
mkdirSync('www');
for (const f of files) cpSync(f, `www/${f}`);
console.log(`Copied ${files.length} files to www/`);
