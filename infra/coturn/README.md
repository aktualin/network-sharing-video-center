# coturn (opsional)

Server TURN **tidak diperlukan** untuk pemakaian normal: PC dan HP di satu
Wi-Fi tersambung langsung (host candidate), tanpa STUN, TURN, atau internet.

Pakai TURN hanya bila:

- mode transport **TCP only** atau **Relay only** dipilih di halaman Jaringan;
- router memakai *AP/Client Isolation* sehingga HP tidak bisa saling/ke PC
  langsung (TURN harus berada di segmen yang bisa dijangkau keduanya);
- ingin menguji jalur relay (B11.3).

## Menjalankan

```bash
cd infra/coturn
TURN_USER=nsvc TURN_PASSWORD='ganti-dengan-password-panjang' docker compose up -d
```

Di Windows tanpa Docker: pasang coturn di WSL2 atau mesin Linux di LAN dengan
`turnserver.conf` yang sama, ditambah `user=nsvc:<password>`.

## Firewall

| Port | Protokol | Guna |
|---|---|---|
| 3478 | UDP + TCP | STUN/TURN |
| 49160–49200 | UDP | relay media |

## Mengisi di aplikasi

Halaman **Jaringan → ICE server → + TURN**:

- `turn:<IP-mesin-coturn>:3478` (UDP)
- `turn:<IP-mesin-coturn>:3478?transport=tcp` (untuk TCP only)
- username/password sama dengan `TURN_USER` / `TURN_PASSWORD`

Tekan **Tes** (memeriksa port, bukan kredensial), **Simpan**, lalu
**Terapkan ke perangkat aktif**. Kolom Transport di halaman Perangkat harus
menunjukkan `… relay` saat mode Relay only.

Password TURN tersimpan di `config.json` server dan dikirim ke HP lewat
`config_update`; aplikasi tidak menulisnya ke log.
