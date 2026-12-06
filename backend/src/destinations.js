/**
 * destinations.js — exposes the server-side destination id → path map.
 *
 * The app only ever sees opaque ids; filesystem paths stay server-side
 * (clients cannot choose an arbitrary path).
 */

import { Router } from 'express';
import { config } from './config.js';

export const destinationsRouter = Router();

export function isAdminAuth(auth) {
  return auth?.type === 'admin' || auth?.user?.role === 'admin';
}

/**
 * GET /destinations → { destinations: [{ id, isDefault }], defaultId, canSelectDestination }
 * Regular users only see their own assigned library; admins see all libraries.
 */
destinationsRouter.get('/', (req, res) => {
  const canSelect = isAdminAuth(req.auth);
  const userDefault = req.auth?.user?.defaultDestinationId;
  const effectiveDefault = (userDefault && userDefault in config.destinations.map)
    ? userDefault
    : (config.destinations.defaultId || null);

  let keys = Object.keys(config.destinations.map);
  if (!canSelect) {
    keys = (userDefault && userDefault in config.destinations.map) ? [userDefault] : [];
  }

  const destinations = keys.map((id) => ({
    id,
    isDefault: id === (canSelect ? effectiveDefault : userDefault)
  }));

  return res.json({
    destinations,
    defaultId: canSelect ? effectiveDefault : (userDefault || null),
    canSelectDestination: canSelect
  });
});

/**
 * Resolve a requested destination id to its absolute path.
 *
 * - empty/undefined id → user's default destination (when configured) else server default
 * - unknown id → throws a caller-readable error
 * @returns {{ id: string, path: string|null }}
 */
export function resolveDestination(requestedId, userDefaultId = null) {
  const { map, defaultId } = config.destinations;
  const fallback = (userDefaultId && userDefaultId in map) ? userDefaultId : defaultId;
  const id = (requestedId ?? '').toString().trim() || fallback;
  if (!id) return { id: '', path: null };
  const path = map[id];
  if (!path) {
    const err = new Error(`Unknown destination "${id}". Known ids: ${Object.keys(map).join(', ') || 'none'}.`);
    err.code = 'INVALID_DESTINATION';
    throw err;
  }
  return { id, path };
}
