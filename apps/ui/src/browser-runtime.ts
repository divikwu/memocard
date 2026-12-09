import { isBrowserVault } from './client-mode';

// Finish loading before the browser UI mounts, preserving synchronous picker activation.
// Local Web uses the menu bar service for directory-backed storage.
const runtime = isBrowserVault ? await import('./browser-vault') : undefined;

export const browserTransport = runtime?.browserTransport;
export const getBrowserVaultBinding = () => runtime?.getBrowserVaultBinding() ?? null;
export const readBrowserAsset = (...args: Parameters<typeof import('./browser-vault').readBrowserAsset>) =>
  runtime!.readBrowserAsset(...args);
