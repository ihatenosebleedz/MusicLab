/**
 * manage-users.js — Create, update, list, or delete MusicLab user accounts.
 *
 * Usage:
 *   node scripts/manage-users.js list
 *   node scripts/manage-users.js set <username> <password> [defaultDestinationId] [displayName] [role]
 *   node scripts/manage-users.js delete <username>
 */

import { hashPassword } from '../src/passwords.js';
import {
  listUsers,
  upsertUser,
  deleteUserById,
  backfillUnownedJobsByDestination
} from '../src/db.js';

const [, , command, ...args] = process.argv;

function usage() {
  console.log(`Usage:
  node scripts/manage-users.js list
  node scripts/manage-users.js set <username> <password> [defaultDestinationId] [displayName] [role]
  node scripts/manage-users.js delete <username>`);
}

if (command === 'list') {
  const users = listUsers();
  if (users.length === 0) {
    console.log('No users configured.');
  } else {
    console.table(users);
  }
} else if (command === 'set') {
  const [rawUsername, password, destinationId, displayName, role] = args;
  if (!rawUsername || !password) {
    usage();
    process.exit(1);
  }
  const username = rawUsername.trim().toLowerCase();
  const user = upsertUser({
    id: username,
    username,
    displayName: displayName?.trim() || (username.charAt(0).toUpperCase() + username.slice(1)),
    passwordHash: hashPassword(password),
    defaultDestinationId: destinationId?.trim() || username,
    role: role?.trim() || 'user'
  });
  const backfilled = backfillUnownedJobsByDestination(user.id, user.defaultDestinationId);
  console.log(`Saved user "${user.username}" (destination: ${user.defaultDestinationId || 'none'}, role: ${user.role}, backfilled jobs: ${backfilled}).`);
} else if (command === 'delete') {
  const [rawUsername] = args;
  if (!rawUsername) {
    usage();
    process.exit(1);
  }
  const username = rawUsername.trim().toLowerCase();
  const deleted = deleteUserById(username);
  console.log(deleted ? `Deleted user "${username}".` : `User "${username}" not found.`);
} else {
  usage();
  process.exit(command ? 1 : 0);
}
