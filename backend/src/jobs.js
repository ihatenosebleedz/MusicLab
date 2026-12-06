/**
 * jobs.js — Import jobs routes.
 */

import { Router } from 'express';
import { v4 as uuidv4 } from 'uuid';
import { parseAppleMusicUrl } from './urlParser.js';
import { insertJob, updateJob, getJob, getActiveJobByUrl, listJobs, deleteFinishedJobs, deleteJobById } from './db.js';
import { enqueueJob, cancelJob } from './jobRunner.js';
import { resolveDestination, isAdminAuth } from './destinations.js';
import { fetchCatalogMetadata } from './appleMusic.js';

export const jobsRouter = Router();

function cleanOptionalText(value, maxLen = 256) {
  if (typeof value !== 'string') return null;
  const trimmed = value.trim();
  return trimmed ? trimmed.slice(0, maxLen) : null;
}

function cleanArtworkUrl(value) {
  if (typeof value !== 'string') return null;
  const trimmed = value.trim();
  if (!trimmed || trimmed.length > 1024) return null;
  if (!trimmed.startsWith('https://') && !trimmed.startsWith('http://')) return null;
  return trimmed;
}

function isPlaceholderJobName(name, parsedType) {
  if (!name) return true;
  const trimmed = name.trim();
  return trimmed.startsWith(`${parsedType} import (`) ||
    trimmed.startsWith(`${parsedType.charAt(0).toUpperCase()}${parsedType.slice(1)}: `);
}

// POST /jobs — Submit import job
jobsRouter.post('/', (req, res) => {
  const { url, name, artistName, artworkUrl, destinationId } = req.body || {};
  const ownerUserId = req.auth?.userId ?? null;
  const isAdmin = isAdminAuth(req.auth);
  const userDefaultDestinationId = req.auth?.user?.defaultDestinationId ?? null;

  const parsed = parseAppleMusicUrl(url);
  if (!parsed.valid) {
    return res.status(400).json({
      error: {
        code: 'INVALID_URL',
        message: 'The provided URL is not a valid Apple Music catalog link.',
        details: parsed.error
      }
    });
  }

  // Non-admin users may only download to their own assigned library.
  // Admin (`bryon`) and static server tokens may pick any configured destination.
  const requestedDest = (destinationId ?? '').toString().trim();
  if (!isAdmin) {
    if (!userDefaultDestinationId) {
      return res.status(403).json({
        error: {
          code: 'DESTINATION_FORBIDDEN',
          message: 'Your account does not have an assigned music library.'
        }
      });
    }
    if (requestedDest && requestedDest !== userDefaultDestinationId) {
      return res.status(403).json({
        error: {
          code: 'DESTINATION_FORBIDDEN',
          message: 'You can only download to your own library.'
        }
      });
    }
  }

  // Server-side destination id → absolute path (defaults to user's library, then server default).
  let destination;
  try {
    destination = resolveDestination(
      isAdmin ? destinationId : userDefaultDestinationId,
      userDefaultDestinationId
    );
  } catch (err) {
    if (err.code === 'INVALID_DESTINATION') {
      return res.status(400).json({
        error: { code: 'INVALID_DESTINATION', message: err.message }
      });
    }
    throw err;
  }

  // Deduplication / active job check (scoped per user so two users can queue the same item)
  const activeExisting = getActiveJobByUrl(parsed.cleanUrl, ownerUserId);
  if (activeExisting) {
    return res.status(409).json({
      error: {
        code: 'JOB_ALREADY_ACTIVE',
        message: 'An import job for this item is already active.',
        details: activeExisting
      }
    });
  }

  const id = uuidv4();
  const now = new Date().toISOString();
  const cleanName = cleanOptionalText(name);
  const cleanArtist = cleanOptionalText(artistName);
  const cleanArt = cleanArtworkUrl(artworkUrl);
  const jobRecord = {
    id,
    type: parsed.type,
    url: parsed.cleanUrl,
    name: cleanName || `${parsed.type} import (${parsed.id})`,
    artist_name: cleanArtist,
    artwork_url: cleanArt,
    state: 'queued',
    stage: 'resolving',
    progress_hint: 'Job enqueued',
    destination_id: destination.id || null,
    destination_path: destination.path,
    owner_user_id: ownerUserId,
    created_at: now,
    updated_at: now
  };

  insertJob(jobRecord);
  enqueueJob(id);

  // If the client omitted artist/artwork (e.g. Share Sheet URL import), enrich cleanly in the background.
  if (!cleanArtist || !cleanArt) {
    fetchCatalogMetadata(parsed)
      .then((meta) => {
        if (!meta) return;
        const patch = {};
        if (!cleanArtist && meta.artistName) patch.artist_name = meta.artistName;
        if (!cleanArt && meta.artworkUrl) patch.artwork_url = meta.artworkUrl;
        if (meta.title && isPlaceholderJobName(cleanName, parsed.type)) {
          patch.name = meta.artistName ? `${meta.artistName} \u2014 ${meta.title}` : meta.title;
        }
        if (Object.keys(patch).length > 0) {
          updateJob(id, patch);
        }
      })
      .catch(() => {});
  }

  const created = getJob(id, ownerUserId);
  return res.status(201).json(created);
});

// GET /jobs — List import jobs (strictly scoped to signed-in user when user auth)
jobsRouter.get('/', (req, res) => {
  const ownerUserId = req.auth?.userId ?? null;
  const { status = 'all', limit = '50' } = req.query;
  const parsedLimit = Math.min(Math.max(parseInt(limit, 10) || 50, 1), 100);
  const jobs = listJobs(status, parsedLimit, ownerUserId);
  return res.json({ jobs });
});

// DELETE /jobs/done — Remove completed and cancelled jobs for the signed-in user
jobsRouter.delete('/done', (req, res) => {
  const ownerUserId = req.auth?.userId ?? null;
  const deleted = deleteFinishedJobs(ownerUserId);
  return res.json({ deleted });
});

// DELETE /jobs/:id — Remove a single finished/failed/cancelled job
jobsRouter.delete('/:id', (req, res) => {
  const ownerUserId = req.auth?.userId ?? null;
  const job = getJob(req.params.id, ownerUserId);
  if (!job) {
    return res.status(404).json({
      error: {
        code: 'JOB_NOT_FOUND',
        message: `Job ${req.params.id} does not exist.`
      }
    });
  }
  const deleted = deleteJobById(req.params.id, ownerUserId);
  if (deleted === 0) {
    return res.status(400).json({
      error: {
        code: 'CANNOT_DELETE',
        message: `Job ${req.params.id} is active and cannot be deleted; cancel it first.`
      }
    });
  }
  return res.json({ deleted });
});

// GET /jobs/:id — Inspect single job
jobsRouter.get('/:id', (req, res) => {
  const ownerUserId = req.auth?.userId ?? null;
  const job = getJob(req.params.id, ownerUserId);
  if (!job) {
    return res.status(404).json({
      error: {
        code: 'JOB_NOT_FOUND',
        message: `Job ${req.params.id} does not exist.`
      }
    });
  }
  return res.json(job);
});

// POST /jobs/:id/cancel — Cancel active job
jobsRouter.post('/:id/cancel', (req, res) => {
  const ownerUserId = req.auth?.userId ?? null;
  const job = getJob(req.params.id, ownerUserId);
  if (!job) {
    return res.status(404).json({
      error: {
        code: 'JOB_NOT_FOUND',
        message: `Job ${req.params.id} does not exist.`
      }
    });
  }

  const activeStates = ['queued', 'resolving', 'downloading', 'processing', 'waiting_for_navidrome', 'verifying'];
  if (!activeStates.includes(job.state)) {
    return res.status(400).json({
      error: {
        code: 'CANNOT_CANCEL',
        message: `Job ${job.id} is in state "${job.state}" and cannot be cancelled.`
      }
    });
  }

  cancelJob(job.id);

  return res.json({
    id: job.id,
    state: 'cancelled',
    cancelledAt: new Date().toISOString()
  });
});
