# 02 — Arsitektur & Diagram

## Komponen Server (`media_server`)

```mermaid
flowchart TB
  subgraph UI[UI Fluent]
    Shell[AppShell / NavigationView]
    PBeranda[Beranda] & PPerangkat[Perangkat] & PKonten[Konten] & PStage[Stage] & PJaringan[Jaringan] & PLog[Log]
    Output[OutputWindow fullscreen]
  end

  subgraph Core
    ServerService[ServerService shelf :45678 /health /ws /api]
    SignalingHub[SignalingHub router pesan + auth role]
    ConfigStore[ConfigStore JSON]
    Logger[Logger memori + file]
  end

  subgraph Features
    Mdns[MdnsBroadcaster nsd]
    DeviceRegistry[DeviceRegistry ping/stats/role/block]
    PeerManager[PeerManager deviceId→RTCPeerConnection]
    Relay[RelayManager hub + RelayLeaf]
    RendererPool[RendererPool]
    ContentRegistry[ContentRegistry live/file/youtube]
    Stage[StageController preview/program/scenes]
    Quality[QualityManager budget→quality_request]
    Mixer[AudioMixer]
    Player[Player media_kit per slot]
    YouTube[YouTubeSlot webview]
    Upload[UploadService /api/upload + UploadChain]
    Wallpaper[WallpaperService]
  end

  ServerService --> SignalingHub
  SignalingHub --> DeviceRegistry
  SignalingHub --> PeerManager
  SignalingHub --> Relay
  PeerManager --> Relay
  SignalingHub --> Stage
  SignalingHub --> ContentRegistry
  SignalingHub --> Wallpaper
  ServerService --> Upload --> ContentRegistry
  PeerManager --> ContentRegistry
  PeerManager --> RendererPool
  ContentRegistry --> Stage
  Stage --> Quality --> SignalingHub
  Stage --> Mixer
  Stage --> Player
  Stage --> YouTube
  Stage -->|stage_state| SignalingHub
  ConfigStore --> ServerService & Mdns & PeerManager & Quality
  UI --> Stage & DeviceRegistry & ContentRegistry & ConfigStore & Logger
  Output --> Stage
```

Semua komponen di `Features` dan `Core` adalah Riverpod provider (lihat `04-code-structure.md`). UI hanya membaca state dan memanggil aksi; tidak ada logika jaringan di widget.

### Relay (v3 — Stage 3–4)

`RelayManager` menerima `MediaSource` yang sudah didecode `PeerManager`. Di
**hub**, ia menghitung tree dari laporan HP (`topology_builder`), mengirim
penugasan beralamat ke tiap node, lalu membuka satu `RTCPeerConnection` per
anak langsung dan meng-`addTrack` track dari stream yang sama. Di
**sub-relay**, ia memakai stream yang baru diterima dari induk sebagai sumber
fan-out ke anak-anaknya. `RelayLeaf` adalah sisi penerima: menerima
`relay_offer`, memvalidasi `from == parentId`, menjawab, dan mendaftarkan
stream masuk sebagai sumber live
(`sourceId` = `relay-<ip>_<port>:relay:<streamId>`) sehingga stage/auto-show
berjalan sama seperti sumber HP biasa.

Keduanya **bukan pengganti** `PeerManager`: setiap node tetap menampilkan
stream yang sama di layarnya sendiri (tidak dirender dua kali). Sinyal relay
tetap lewat HP karena PC belum punya kanal ke PC lain — lihat
[`03-protocol.md`](03-protocol.md) bagian "Hub/Relay Topology".
Peran hub dipilih manual di halaman Jaringan (`relayHubEnabled`); node lain
menerima penugasan otomatis. Batas anak per node: `maxRelayLeaves` (default
20, terpisah dari `maxStreams`). PC yang tidak menerima penugasan tetap
berperilaku seperti v2 (mesh).

**Failover (Stage 4).** Hub mengirim `hub_heartbeat` 500 ms. HP memantau
heartbeat hub aktif dan, setelah 1,5 s tanpa sampel, mempromosikan backup yang
di-pin operator (`relayBackupHubId`, diumumkan hub lewat
`topology_update.backupId`) lewat `hub_failover`. Backup menjadi hub secara
runtime tanpa mengubah config, lalu mengumumkan peran + heartbeat-nya sendiri;
HP membuka sesi media baru ke hub itu. Tanpa backup yang terhubung, HP kembali
ke mesh. Aturan waktu/konflik ada di `shared/lib/src/hub_failover.dart` supaya
kedua sisi memakai keputusan yang sama; `features/relay/hub_election.dart`
hanya re-export + helper server. Bila dua PC sama-sama hub, id terkecil menang
dan yang kalah menerima `error{TOPOLOGY_CONFLICT}` lalu berhenti menjadi hub.
Jalur ini **belum diuji fisik**; lihat `13-scale-100-design.md` §13.

### Upload berantai (v3 — Stage 5)

`UploadService` (server) tetap menerima `POST /api/upload`, tetapi sekarang
**selalu** menghitung SHA-256 saat menulis chunk dan memverifikasi field
`checksum` dari HP (beda → `400 checksum_mismatch`, berkas dihapus).
`PullTokenStore` menerbitkan token tarik per berkas (1 jam) supaya PC yang
tidak punya `sessionToken` bisa `GET /api/files/:id` — termasuk dengan
`Range` untuk resume.

`UploadChain` (hub) memakai `childOwners` untuk menentukan anak yang harus
menarik berkas, lalu menitipkan `file_uploaded{to, from, checksum,
pullToken, sourceHubId}` lewat HP pemilik anak. `ChainDownloader` (node)
menarik dari `http://<from>/api/files/<id>`, menyimpan `<fileId>.part`,
memverifikasi checksum, mengganti nama, mendaftarkan, lalu mengumumkan ulang
dan meneruskan perintah ke anaknya sendiri. Rantai berhenti di leaf.

HP hanya meng-upload **sekali** bila semua PC mengumumkan
`server_info.chainUpload`, hub mengumumkan `topology_update.chainUpload`, dan
tree punya anak; selain itu ia mengirim langsung ke setiap PC (mesh). Bila hub
menolak menyebarkan atau upload ke hub gagal, HP mengirim ke PC lain supaya
tidak ada yang kehilangan berkas. Keputusan ini fungsi murni
(`planUploadTargets`) dan diuji tanpa jaringan. Bukti otomatis + batas yang
**belum teruji** ada di `13-scale-100-design.md` §14.

## Komponen Remote (`media_remote`)

```mermaid
flowchart TB
  Discovery[MdnsScanner + DiscoveryScreen]
  Signaling[SignalingClient ws reconnect/backoff]
  Session[SessionStore token/role/serverIp]
  Sender[RtcSender camera/screen + audio]
  FgService[ScreenCaptureService Kotlin foreground]
  Stats[StatsReporter getStats 2s]
  Quality[QualityApplier setParameters]
  Home[HomeScreen banner ON AIR]
  Upload[UploadScreen + UploadService dio]
  YT[YouTubeScreen]
  Studio[StudioControlScreen operator]

  Discovery --> Signaling --> Session
  Signaling -->|offer/answer/ice| Sender
  Sender --> FgService
  Sender --> Stats --> Signaling
  Signaling -->|quality_request| Quality --> Sender
  Signaling -->|stage_state| Home
  Home --> Sender & Upload & YT & Studio
  Upload -->|HTTP Bearer + checksum| ServerAPI[(server /api/upload)]
  Upload -->|chain? planUploadTargets| HubSel[HubSelector]
  HubSel -->|file_uploaded{to} diteruskan| Signaling
  Studio -->|stage_command| Signaling
```

## Sequence

### (a) Discovery → Pairing
```mermaid
sequenceDiagram
  participant R as Remote
  participant M as mDNS
  participant S as Server
  S->>M: register _mediaserver._tcp :45678 TXT ver=1
  R->>M: discover _mediaserver._tcp
  M-->>R: MediaServer-PC (192.168.1.10:45678)
  R->>S: WS connect ws://192.168.1.10:45678/ws
  R->>S: hello {pin, deviceId, name, model, caps}
  alt PIN salah / diblokir
    S-->>R: error {code: AUTH_FAILED}
    S->>R: close
  else PIN benar
    S-->>R: hello_ack {sessionToken, role, config}
    S->>S: DeviceRegistry.add
    Note over R,S: semua pesan R→S berikutnya membawa token di amplop
    loop tiap 2 s
      S->>R: ping {t}
      R-->>S: pong {t} + token
    end
  end
```

### (b) Negosiasi WebRTC per device
```mermaid
sequenceDiagram
  participant R as Remote
  participant S as Server (PeerManager)
  R->>R: getUserMedia / getDisplayMedia
  R->>R: pc = RTCPeerConnection(config) ; addTrack
  R->>S: stream_started {streamId, kind, w, h}
  R->>S: offer {streamId, sdp}
  S->>S: pc[deviceId] ??= create ; setRemote ; createAnswer
  S-->>R: answer {streamId, sdp}
  par ICE
    R->>S: ice {streamId, candidate}
    S->>R: ice {streamId, candidate}
  end
  S->>S: onTrack → MediaSource → ContentRegistry.add
```

### (c) Share → Slot → Take → ON AIR
```mermaid
sequenceDiagram
  participant R as Remote
  participant S as Server
  participant O as Operator UI
  R->>S: stream_started
  S->>S: ContentRegistry.add(source)
  O->>S: assignSlot(preview, 0, sourceId)
  S->>R: stage_state {status: preview, slot: 0, layout}
  O->>S: take(fade)
  S->>S: program = preview ; recompute status tiap device
  S->>R: stage_state {status: on_air, slot: 0, layout}
  S->>S: QualityManager.recompute
```

### (d) quality_request saat pindah slot
```mermaid
sequenceDiagram
  participant O as Operator
  participant S as StageController
  participant Q as QualityManager
  participant R as Remote
  O->>S: setPreviewLayout(grid2x2) ; take
  S->>Q: onStageChanged(program)
  Q->>Q: slot utama=high, slot kecil=low, cap total ≤ budget
  Q->>R: quality_request {profile: low, maxBitrate: 600000, maxFps: 20}
  R->>R: sender.setParameters(encodings[0].maxBitrate…)
```

### (e) show_request
```mermaid
sequenceDiagram
  participant R as Remote
  participant S as Server
  participant O as Operator UI
  R->>S: show_request {sourceId?}
  alt auto-approve & ada slot kosong Program
    S->>S: assign ke slot kosong
    S-->>R: show_response {approved: true}
  else manual
    S->>O: InfoBar "X ingin tampil" [Program][Preview][Tolak]
    O->>S: pilih
    S-->>R: show_response {approved, target}
  end
```

### (f) Upload file lalu tampil
```mermaid
sequenceDiagram
  participant R as Remote
  participant S as Server
  R->>R: SHA-256 berkas (streaming, sebelum kirim)
  R->>S: POST /api/upload (Bearer, multipart file + checksum + chain?)
  S->>S: tulis chunk + hitung SHA-256 ; cocokkan checksum
  S->>S: validasi ekstensi/ukuran ; ContentRegistry.addFile
  S-->>R: 200 {ok, fileId, name, size, checksum, chain, childCount}
  S->>S: broadcast file_uploaded
  Note over R,S: Bila chain: hub menitipkan file_uploaded{to} lewat HP<br/>Node menarik GET /api/files/:id (Range + pull token)
  Note over S: Operator drag file ke slot → media_kit Player
```

### (g) URL YouTube
```mermaid
sequenceDiagram
  participant R as Remote
  participant S as Server
  R->>R: parse URL → videoId
  R->>S: youtube_open {videoId, title?}
  S->>S: cek jumlah aktif < 2 ; ContentRegistry.addYouTube
  S->>S: slot → webview embed/<id>?autoplay=1&enablejsapi=1
  R->>S: youtube_close {videoId}
  S->>S: hapus sumber ; kosongkan slot
```

## Prinsip

- **Satu PeerConnection per device**, banyak track. Mengurangi overhead ICE dan memudahkan pembacaan transport per device.
- **ContentRegistry adalah sumber kebenaran** daftar sumber; Stage hanya merujuk `sourceId`.
- **StageController murni** (tanpa I/O) agar bisa di-unit-test; efek samping (kirim `stage_state`, `quality_request`) dilakukan listener provider.
- **RendererPool** memisahkan `MediaStream` dari `RTCVideoRenderer`; satu stream → banyak renderer, dibuat lazy, dispose saat tidak terlihat.
