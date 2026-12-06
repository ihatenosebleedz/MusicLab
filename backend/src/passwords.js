/**
 * passwords.js — scrypt password hashing and opaque session token utilities.
 */

import { createHash, randomBytes, scryptSync, timingSafeEqual } from 'crypto';

const SCRYPT_KEY_LEN = 64;

/** Hash a plaintext password with a fresh 16-byte random salt using scrypt. */
export function hashPassword(password) {
  if (typeof password !== 'string' || password.length === 0) {
    throw new Error('Password must be a non-empty string.');
  }
  const salt = randomBytes(16).toString('hex');
  const derived = scryptSync(password, salt, SCRYPT_KEY_LEN).toString('hex');
  return `scrypt$${salt}$${derived}`;
}

/** Verify a plaintext password against a stored `scrypt$<salt>$<hex>` hash. */
export function verifyPassword(password, storedHash) {
  if (typeof password !== 'string' || typeof storedHash !== 'string') return false;
  const parts = storedHash.split('$');
  if (parts.length !== 3 || parts[0] !== 'scrypt') return false;
  const [, salt, expectedHex] = parts;
  if (!salt || !expectedHex) return false;

  try {
    const expected = Buffer.from(expectedHex, 'hex');
    const actual = scryptSync(password, salt, expected.length);
    if (expected.length !== actual.length) return false;
    return timingSafeEqual(expected, actual);
  } catch {
    return false;
  }
}

/** SHA-256 hex digest of a session token for database storage and lookup. */
export function sha256Hex(token) {
  return createHash('sha256').update(String(token), 'utf8').digest('hex');
}

/** Generate a cryptographically random MusicLab session bearer token. */
export function generateSessionToken() {
  return `ml_sess_${randomBytes(32).toString('hex')}`;
}
