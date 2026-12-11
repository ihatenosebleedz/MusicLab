MusicLab

Your music. Your server. One tap away.

Import songs, albums, and playlists from Apple Music directly into your personal Navidrome library using the native iOS Share Sheet.

<p align="center">
  <img src="docs/assets/AppIcon-Rounded.png" width="128" alt="MusicLab">
</p>
<p align="center">
  <a href="#features"><img src="https://img.shields.io/badge/iOS-26.0%2B-FA2D4B?logo=apple" alt="iOS 26+"></a>
  <a href="#building-from-linux"><img src="https://img.shields.io/badge/Built_on-Linux_via_xtool-blue?logo=linux" alt="Linux xtool"></a>
  <a href="#backend-setup"><img src="https://img.shields.io/badge/Backend-Node.js_22%2B-339933?logo=node.js" alt="Node.js 22+"></a>
  <a href="#backend-setup"><img src="https://img.shields.io/badge/Server-Navidrome_Ready-00A4DC?logo=airplay" alt="Navidrome"></a>
</p>
<p align="center">
  <a href="#getting-started">Get Started</a> ·
  <a href="https://github.com/ihatenosebleedz/MusicLab/releases">Releases</a> ·
  <a href="docs/SETUP_GUIDE.md">Setup Guide</a>
</p>

⸻

See It in Action

<p align="center">
  <img src="docs/assets/demo.gif" width="300" alt="MusicLab import demonstration">
</p>

From Apple Music to Your Library

1. Find something to listen to. Browse Apple Music and choose a song, album, or playlist.
2. Share it with MusicLab. Select Add to MusicLab from the iOS Share Sheet.
3. Watch the queue. Track download progress, speed, and estimated completion time.
4. Start listening. Your music is organized and available through Navidrome.

Apple Music
    │
    ▼
iOS Share Sheet
    │
    ▼
MusicLab Shortcut
    │
    ▼
MusicLab iOS App
    │
    ▼
MusicLab Backend
    │
    ▼
Navidrome Library

⸻

Features

Discover & Download

Feature	Description
Apple Music Search	Browse and search for music directly in the app.
Individual Downloads	Download individual songs without importing an entire album.
Album Downloads	Import complete albums with their associated metadata and artwork.
Playlist Downloads	Import public Apple Music playlists and personal MusicKit library playlists.
Full Pagination	Browse collections containing more than 100 tracks.
Ordered Playlists	Preserve playlist order with automatically generated .m3u8 files.
Artist Pages	Browse artist profiles with associated artwork.

Playback & Queue

* Live Download Progress: Track individual downloads with track numbers, decryption progress, and completion percentages.
* Download Statistics: View real-time throughput in MB/s and estimated completion times.
* Audio Previews: Stream free 30-second Apple Music previews from search results, song details, album and playlist tracklists.
* Mini-Player: Control previews with a floating player and playback progress.
* Background Monitoring: Poll active jobs using BGAppRefreshTask support.
* Notifications: Receive foreground notifications when download jobs update.
* Persistent Queue: Keep track of jobs, clear completed downloads, or dismiss individual entries.

Accounts & Personalization

* Multi-User Accounts: Individual accounts with scrypt-hashed passwords and isolated download queues.
* Profile Pictures: Synchronize custom profile pictures across devices.
* Multiple Libraries: Switch between configured library destinations or select a destination per import.
* Administrator Controls: Restrict library destination selection to administrators.
* Live Themes: Choose from Music Red, Pride, Blue, Green, Purple, Orange, and Indigo.
* Preserved Navigation: Change themes without losing search queries, filters, results, or navigation state.
* Developer Mode: Enable execution logs through Settings.

Built for Self-Hosting

* Node.js Backend: Run your own backend alongside Navidrome.
* Linux Development: Build the iOS application using Swift Package Manager and xtool, without requiring a Mac or Xcode.
* Direct Connections: Communicate directly with your server over LAN or Tailscale.

⸻

Getting Started

MusicLab has two main components:

Component	Purpose
MusicLab iOS App	Browse Apple Music, manage downloads, and monitor the queue.
MusicLab Backend	Process imports, manage download jobs, and organize your music library.

Requirements

Before installing MusicLab, you’ll need:

* An iPhone running iOS 26 or later.
* A server running Node.js 22 or later.
* An existing Navidrome installation.
* The required downloader and DRM dependencies configured on your server.

1. Backend Setup

The backend runs on your server or home-lab host alongside Navidrome.

Clone the repository and install dependencies:

git clone https://github.com/ihatenosebleedz/MusicLab.git
cd MusicLab/backend
npm install

Generate your authentication token and configure the environment:

npm run generate-token
cp .env.example .env

Edit .env to configure your server paths, authentication settings, and library destinations.

Start the backend:

npm start

Need help? The Self-Hosting Setup Guide covers the complete installation process, including service configuration, amdl, DRM helpers, and Navidrome integration.

2. Install the iOS App

Choose your preferred installation method.

Option A: SideStore (Recommended)

SideStore supports automatic update notifications whenever a new MusicLab release becomes available.

<p align="center">
  <a href="sidestore://source?url=https://raw.githubusercontent.com/ihatenosebleedz/MusicLab/master/community-source.json">
    <img src="https://img.shields.io/badge/SideStore-Add_Source-6B52AE?style=for-the-badge&logo=apple&logoColor=white" alt="Add MusicLab source">
  </a>
</p>

1. Open the source link above on your iPhone.
2. Alternatively, navigate to SideStore → Sources → (+) Add Source.
3. Add this repository:

https://raw.githubusercontent.com/ihatenosebleedz/MusicLab/master/community-source.json

4. Find MusicLab in your sources and tap Install.
5. SideStore will notify you when an update is available.

Option B: Direct Sideloading

1. Download the latest MusicLab.ipa from GitHub Releases.
2. Install it using a compatible sideloading solution, such as TrollStore, AltStore, or LiveContainer.
3. Open MusicLab and configure your backend connection.

3. Connect to Your Backend

On your first launch, enter:

Setting	Value
Backend URL	Your server’s reachable address.
Authentication Token	The secret token generated during backend setup.

For example, a server accessible through Tailscale might use:

http://100.x.y.z:3000

Your iPhone must be able to reach the backend over your local network or Tailscale.

4. Install the Share Sheet Shortcut

The shortcut connects Apple Music’s Share Sheet to MusicLab.

<p align="center">
  <a href="https://www.icloud.com/shortcuts/15de06d0d8034d8c850174ff9e0ebea5">
    <img src="https://img.shields.io/badge/iOS_Shortcut-Add_to_MusicLab-FA2D4B?style=for-the-badge&logo=shortcuts&logoColor=white" alt="Install Add to MusicLab shortcut">
  </a>
</p>

1. Open Add to MusicLab on your iPhone.
2. Add the shortcut to your Shortcuts app.
3. Open Apple Music and share a song, album, or playlist.
4. Scroll down in the Share Sheet and select Edit Actions.
5. Find Add to MusicLab, tap (+), and add it to Favorites.

That’s it! You can now send music to your personal library directly from Apple Music.

⸻

Architecture

MusicLab uses a native SwiftUI application connected to a self-hosted Node.js backend.

<details>
<summary><strong>View architecture diagram</strong></summary>
flowchart TD
    subgraph iOS ["iOS Device"]
        AM["Apple Music"] -->|Share Sheet| SC["Add to MusicLab Shortcut"]
        SC -->|musiclab://import| APP["MusicLab App (SwiftUI)"]
    end
    subgraph Server ["Linux Server / Tailscale"]
        APP -->|"POST /jobs (Bearer Token)"| API["MusicLab Backend (Node.js / Express)"]
        API --> JOB["Job Runner & Progress Parser"]
        JOB --> AMDL["amdl CLI Downloader"]
        AMDL -->|"DRM Decryption"| WRP["wrapper-lite DRM Service"]
        AMDL -->|"FLAC / ALAC"| LIB["Music Library"]
        API -->|"Write .m3u8 playlists"| LIB
        LIB -->|"Automatic Library Scan"| NAV["Navidrome"]
    end
</details>

Technology Stack

Component	Technology
iOS Application	SwiftUI
Backend	Node.js / Express
Authentication	Bearer Tokens
Downloader	amdl
Audio Formats	FLAC / ALAC
DRM Service	wrapper-lite
Music Server	Navidrome
Build Toolchain	Swift / xtool

⸻

Building from Linux

MusicLab can be developed and built on Linux without a Mac or Xcode.

The iOS application uses Swift Package Manager and xtool.

Run Tests

cd MusicLab
swift build --target MusicLabCoreTests-test-runner -Xlinker --allow-shlib-undefined
.build/debug/MusicLabCoreTests-test-runner

Build the Application

xtool dev build

Package an Unsigned IPA

mkdir -p /tmp/payload/Payload
cp -R xtool/MusicLab.app /tmp/payload/Payload/
(cd /tmp/payload && zip -r MusicLab.ipa Payload)

⸻

Security & Privacy

MusicLab is designed around self-hosting and keeping your music infrastructure under your control.

Protection	Implementation
Direct Communication	The iOS app communicates directly with your backend over LAN or Tailscale.
Token Authentication	Constant-time Bearer Token verification.
Password Security	User passwords are stored using scrypt hashing.
Sanitized Logs	Sensitive tokens are redacted from job logs before being displayed.
Queue Isolation	Each user has an independent download queue.

⸻

Documentation & Resources

Resource	Description
Self-Hosting Setup Guide	Backend installation and configuration.
GitHub Releases	Download the latest iOS release.
SideStore Source	Add MusicLab to SideStore.

⸻

License

MusicLab is licensed under the MIT License.

Apple Music is a trademark of Apple Inc. MusicLab is an independent open-source project for personal music library integration and is not affiliated with or endorsed by Apple Inc.