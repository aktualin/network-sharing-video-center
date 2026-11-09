# 08 — Desain Stage Compositor

## Model Data

```dart
class SlotRect { final double x, y, w, h; final int z; }           // relatif 0–1
class StageLayout {
  final String id, name; final List<SlotRect> slots;
  final double cornerRadius; final double borderWidth;
}
enum SlotFit { contain, cover }
class Slot {
  final int index; final String? sourceId; final SlotFit fit;
  final bool muted; final bool showLabel; final String? label;
}
class StageBus { final String layoutId; final List<Slot> slots; }   // preview atau program
enum Transition { cut, fade }
class StageState {
  final StageBus preview, program; final Transition transition;
  final Map<String, DateTime> lostSince;   // sourceId → waktu hilang
  final bool autoFill;
  final int lostGraceSec;
}
class Scene {
  final String id, name; final String layoutId;
  final List<SceneSlot> slots;   // SceneSlot { index, deviceId?, kind?, sourceId? }
  final int? hotkey;             // 1–9
}
```

Scene menyimpan `deviceId + kind` (bukan hanya `sourceId`) agar tetap cocok setelah HP reconnect dengan `streamId` berbeda. Untuk file/YouTube, `sourceId` disimpan langsung.

## Layout Bawaan

| id | slot | rect (x, y, w, h) |
|---|---|---|
| `single` | 1 | (0,0,1,1) |
| `side_by_side` | 2 | (0,0,.5,1) (.5,0,.5,1) |
| `grid2x2` | 4 | (0,0,.5,.5) (.5,0,.5,.5) (0,.5,.5,.5) (.5,.5,.5,.5) |
| `grid3x3` | 9 | kolom/baris 1/3 |
| `pip1` | 2 | (0,0,1,1 z0) (.70,.70,.27,.27 z1) |
| `pip3` | 4 | (0,0,1,1 z0) + 3 kotak .22×.22 di kanan atas→bawah (x=.76, y=.04/.30/.56, z1) |
| `spotlight_filmstrip` | 5 | (0,0,1,.78) + 4 slot (.25 lebar, y=.80, h=.19) |

Slot index 0 selalu dianggap **slot utama** (untuk audio mode `main_slot` dan profil `high`).

## Aksi StageController (murni, sinkron)

| Aksi | Efek |
|---|---|
| `setLayout(bus, layoutId)` | ganti layout; slot yang masih ada indeksnya dipertahankan, kelebihan dibuang, kekurangan kosong |
| `assignSlot(bus, index, sourceId?)` | isi/kosongkan slot |
| `clearSlot(bus, index)` | = assign null |
| `swapSlots(bus, a, b)` | tukar isi |
| `setSlotFit/Mute/Label` | properti slot |
| `take()` | `program = preview` (deep copy), transisi sesuai `transition` |
| `showSingleNow(sourceId)` | `program = single + slot0 = sourceId`; preview tidak berubah |
| `sendToPreview(sourceId)` | isi slot kosong pertama di preview, atau slot 0 bila penuh |
| `recallScene(scene, bus, resolver)` | `resolver(deviceId, kind) → sourceId?`; slot tak ditemukan → null |
| `onSourceLost(sourceId, now)` | catat `lostSince`; slot tetap menampilkan placeholder |
| `onSourceRestored(sourceId)` | hapus dari `lostSince` |
| `tick(now)` | slot dengan `lostSince` > grace → kosongkan (di kedua bus) |
| `onSourceAdded(sourceId)` | jika `autoFill`: isi slot kosong pertama di **program** |
| `setTransition(t)` | cut/fade |

Aturan:
- Satu `sourceId` boleh berada di banyak slot/bus.
- Semua aksi mengembalikan `StageState` baru (immutable).
- Tidak ada I/O; pengiriman `stage_state`, `quality_request`, dan persistensi dilakukan `stage_sync.dart` yang `ref.listen` pada controller.

## Perhitungan Status Device (`stage_sync`)

```
for device in devices:
  programSlots = slot di program yang sourceId.deviceId == device
  previewSlots = slot di preview ...
  status = programSlots.isNotEmpty ? on_air : previewSlots.isNotEmpty ? preview : standby
  if status/slots berubah dari cache → send stage_state
```

Pemicu `QualityManager.recompute(programBus, previewBus)` setiap perubahan **program** atau preview.

## Render

```dart
class StageCanvas extends ConsumerWidget {
  final StageBus bus; final String viewKey; final bool showLabels; final bool isProgram;
  Widget build(ctx, ref) => AspectRatio(aspectRatio: 16/9, child: LayoutBuilder((ctx, box) {
    final layout = layouts[bus.layoutId]!;
    final sorted = [...layout.slots.indexed]..sort((a,b) => a.$2.z.compareTo(b.$2.z));
    return Stack(children: [
      for (final (i, r) in sorted)
        Positioned(left: r.x*box.maxWidth, top: r.y*box.maxHeight,
                   width: r.w*box.maxWidth, height: r.h*box.maxHeight,
                   child: SlotView(slot: bus.slots[i], viewKey: '$viewKey:$i', radius: layout.cornerRadius)),
    ]);
  }));
}
```

- `SlotView` memilih child berdasarkan `ContentType` dari `ContentRegistry`: `RTCVideoView(renderer, objectFit: fit)` / `Video(controller)` media_kit / `Image.file` / `YouTubeSlot` / `Placeholder`.
- Placeholder: kosong → ikon `+` tipis; `signalLost` → ikon sinyal + "Sinyal hilang" + nama HP.
- Label: `Positioned(bottom: 8, left: 8)` chip semi-transparan dengan nama HP.
- Transisi Take: `StageCanvas` Program dibungkus `AnimatedSwitcher(duration: transition == fade ? 300ms : 0ms)` dengan `key: ValueKey(program.hashCode)`; fade memakai `FadeTransition`. Karena renderer di-acquire oleh `SlotView` baru sebelum yang lama dilepas, stream yang sama di kedua state tidak berkedip (RendererPool refcount per `sourceId` + `viewKey` berbeda).
- Border Program merah 2 px + label "ON AIR" di luar canvas (bukan di dalam, agar output TV bersih).
- Output fullscreen memakai `StageCanvas(bus: program, viewKey: 'output', showLabels: config.labelsOnOutput)` tanpa border.

## Output Fullscreen (B7.4)

Output ke TV/monitor memakai **jendela yang sama** yang dipindahkan ke monitor tujuan
(`screen_retriever` untuk daftar monitor + `window_manager.setBounds` + `setFullScreen`),
lalu UI berpindah ke mode output: hanya kanvas Program, tanpa navigasi, tanpa border.

Alasan tidak memakai `desktop_multi_window` (dependensinya dihapus dari pubspec): `MediaStream` dan `RTCVideoRenderer`
hanya ada di isolate asal; engine Flutter kedua tidak bisa merender stream yang sama,
dan `flutter_webrtc` tidak punya kanal lintas-isolate. Jendela terpisah hanya bisa
menampilkan kontrol, bukan video.

Konsekuensi: operator keluar dari mode output lewat tombol "Keluar output" atau tombol
`Esc`, lalu jendela dikembalikan ke posisi semula.

## Drag & Drop

- `SourceList` item = `Draggable<String>(data: sourceId)`.
- Setiap `SlotView` di **Preview** = `DragTarget<String>` → `assignSlot(preview, index, data)`.
- Drop ke Program langsung diizinkan dengan modifier Shift (konfigurasi), default hanya Preview.

## Persistensi

- `StageState` (preview/program/transition) disimpan ke `stage.json` setiap perubahan (debounce 500 ms); dipulihkan saat start dengan semua `sourceId` live dianggap `lost` hingga HP reconnect.
- `scenes.json` daftar scene.
