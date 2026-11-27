# belajar-iac

Konfigurasi _infrastructure as code_ untuk dua VPS di DigitalOcean. OpenTofu menangani _provisioning_ (VPC, _droplet_, firewall), sedangkan Ansible menangani DNS record dan konfigurasi di dalam VPS: Nginx dan aplikasi Express di `vps-1`, serta PostgreSQL di `vps-2`. Aplikasi diakses di `https://iacdemo.artivisi.id`.

## Struktur Repositori

| Folder | Isi |
|---|---|
| `infra-do/` | Konfigurasi OpenTofu untuk VPC, kedua droplet, dan kedua firewall |
| `ansible/` | Playbook Ansible untuk DNS record, PostgreSQL, aplikasi Express, Nginx, dan sertifikat Let's Encrypt |
| `docs/` | Diagram topologi |

Urutan kerja: `tofu apply` di `infra-do/`, lalu `ansible-playbook site.yml` di `ansible/`.

## Topologi

![Diagram topologi case study](docs/topologi-case-study.png)

```mermaid
flowchart LR
    user([Pengguna]) -- "HTTPS ke IP publik" --> vps1
    subgraph vpc["VPC 192.168.10.0/24"]
        vps1["vps-1<br/>Nginx, Express"]
        vps2["vps-2<br/>PostgreSQL"]
    end
    vps1 -- "jaringan privat" --> vps2
    vps2 -. "internet lewat NAT di vps-1" .-> vps1
```

| Droplet | Jaringan | Akses Masuk |
|---|---|---|
| `vps-1` | Publik dan privat | SSH (22), HTTP (80), HTTPS (443), dan ICMP dari internet; TCP dan UDP dari `vps-2` |
| `vps-2` | Privat, tanpa IP publik | TCP, UDP, dan ICMP hanya dari `vps-1` |

Kedua droplet berada di region `sgp1`. `vps-2` dibuat dengan `public_networking = false` sehingga tidak memiliki interface maupun IP publik. Trafik `vps-2` ke internet, misalnya untuk `apt install`, keluar lewat `vps-1`: default route `vps-2` mengarah ke IP privat `vps-1`, lalu `vps-1` meneruskan trafik tersebut dengan NAT (`iptables` MASQUERADE). Akibatnya `vps-2` tidak bisa mengakses internet ketika `vps-1` mati.

Koneksi SSH ke `vps-2` harus melewati `vps-1` sebagai _jump host_ (`ssh -J`).

### IP Privat

IP privat kedua droplet dialokasikan oleh DigitalOcean dan dibaca dari _output_ `vps1_private_ip` serta `vps2_private_ip`. Diagram menuliskan `192.168.10.5` dan `192.168.10.6` sebagai contoh; IP sebenarnya bisa berbeda.

DigitalOcean tidak menyediakan cara untuk menentukan IP privat droplet, karena atribut `ipv4_address_private` di _provider_ hanya bisa dibaca. Menambahkan alamat kedua secara manual di dalam droplet juga tidak berfungsi. Hasil pengujian: VPC hanya meneruskan trafik ke alamat yang dialokasikan DigitalOcean, sehingga ARP ke alamat tambahan tersebut gagal.

DHCP VPC memberikan alamat secara berurutan mulai dari `.2`, dan alamat yang pernah digunakan droplet yang sudah dihapus tidak langsung diberikan lagi. Setelah droplet dibuat ulang, IP privatnya hampir pasti berubah. Inventory Ansible membaca IP terbaru dari `tofu output`, dan aturan `pg_hba.conf` mengizinkan seluruh CIDR VPC.

## Prasyarat

- OpenTofu (diuji dengan v1.13.10)
- Ansible (diuji dengan ansible-core 2.19) dan Python 3
- `doctl` yang sudah login ke akun DigitalOcean pemilik zona DNS
- `curl`
- _Personal access token_ DigitalOcean dengan _scope_ _read_ dan _write_ untuk akun tempat droplet dibuat
- SSH _public key_ yang sudah terdaftar di akun DigitalOcean tersebut

## Provisioning dengan OpenTofu (`infra-do/`)

Semua perintah di bagian ini dijalankan dari folder `infra-do/`.

### Konfigurasi

1. Simpan token di file `.do-token`. Perintah berikut membaca token tanpa menampilkannya dan tanpa mencatatnya di _shell history_:

   ```bash
   read -rs DO_TOKEN && printf '%s' "$DO_TOKEN" > .do-token && unset DO_TOKEN
   chmod 600 .do-token
   ```

   File `.do-token` tercantum di `.gitignore`. Jika file ini tidak ada, `tofu plan` berhenti dengan error dari fungsi `file()`.

2. Sesuaikan `terraform.tfvars`. Semua variabel wajib diisi karena tidak ada yang memiliki nilai _default_.

   | Variabel | Isi |
   |---|---|
   | `ssh_key_name` | Nama SSH key persis seperti yang tertulis di akun DigitalOcean |
   | `region` | _Slug_ region, misalnya `sgp1` |
   | `droplet_size` | _Slug_ ukuran droplet, misalnya `s-1vcpu-1gb` |
   | `vpc_ip_range` | CIDR VPC |

### Menjalankan

```bash
tofu init
tofu plan
tofu apply
```

### Konfigurasi Jaringan saat _First Boot_

Kedua droplet menjalankan skrip cloud-init dari folder `cloud-init/`:

- `vps-1` mengaktifkan IP forwarding dan memasang _service_ systemd `vpc-nat` yang menambahkan rule NAT setiap kali boot.
- `vps-2` mengambil alih konfigurasi netplan dari cloud-init. DigitalOcean memasang default route ke `192.168.10.1` untuk droplet tanpa jaringan publik, dan alamat tersebut tidak meneruskan trafik ke internet. Skrip menyalin konfigurasi tersebut ke `/etc/netplan/60-vpc.yaml`, mengganti default route ke IP privat `vps-1`, lalu menonaktifkan konfigurasi jaringan oleh cloud-init. Alamat IP dan DNS resolver VPC (`192.168.10.254`) tetap digunakan.

`vps-2` dibuat dengan `droplet_agent = false`. Saat cloud-init berjalan, DigitalOcean menginstal agent droplet dari internet, sementara `vps-2` belum memiliki akses internet pada tahap tersebut. Tanpa opsi ini cloud-init `vps-2` tertahan menunggu unduhan dan skrip konfigurasi jaringan tidak pernah dijalankan. Akibatnya _web console_ di panel DigitalOcean tidak tersedia untuk `vps-2`.

Setiap perubahan pada skrip cloud-init membuat OpenTofu menghapus lalu membuat ulang droplet yang bersangkutan.

### Verifikasi

Siapkan variabel _shell_ dari _output_:

```bash
VPS1=$(tofu output -raw vps1_public_ip)
VPS2=$(tofu output -raw vps2_private_ip)
```

1. Periksa status cloud-init dan default route. Hasil yang benar: status `done` di kedua droplet, dan default route `vps-2` mengarah ke IP privat `vps-1`.

   ```bash
   ssh root@$VPS1 'cloud-init status; systemctl is-active vpc-nat.service'
   ssh -J root@$VPS1 root@$VPS2 'cloud-init status; ip -4 route show default'
   ```

   Jika status `error`, periksa `/var/log/cloud-init-output.log` di droplet tersebut. Skrip cloud-init mencetak baris `ERROR:` untuk pemeriksaan yang gagal.

2. Periksa firewall `vps-1` dari luar.

   ```bash
   nc -zv -w5 $VPS1 22     # berhasil
   nc -zv -w5 $VPS1 8080   # timeout, diblokir firewall
   ```

   Pesan `refused` di port 80 dan 443 berarti firewall meneruskan paket tetapi belum ada layanan yang berjalan di port tersebut.

3. Periksa akses internet `vps-2` lewat NAT di `vps-1`.

   ```bash
   ssh -J root@$VPS1 root@$VPS2 'ping -c3 1.1.1.1; getent hosts archive.ubuntu.com'
   ```

### Menghapus Resource

```bash
tofu destroy
```

Penghapusan VPC terkadang gagal dengan error `VPC has members` karena DigitalOcean belum selesai melepas droplet dari VPC. Jalankan `tofu destroy` sekali lagi.

DNS record dibuat oleh Ansible, sehingga `tofu destroy` tidak menghapusnya. Hapus record tersebut dengan `doctl` jika tidak digunakan lagi.

### Isi Folder `infra-do/`

| File | Isi |
|---|---|
| `main.tf` | _Provider_, VPC, kedua droplet, dan kedua firewall |
| `variables.tf` | Deklarasi variabel |
| `terraform.tfvars` | Nilai variabel |
| `outputs.tf` | ID dan CIDR VPC, IP publik `vps-1`, serta IP privat dan ID kedua droplet |
| `cloud-init/vps1.sh.tftpl` | Skrip _first boot_ `vps-1`: IP forwarding dan NAT lewat _service_ systemd `vpc-nat` |
| `cloud-init/vps2.sh.tftpl` | Skrip _first boot_ `vps-2`: default route ke `vps-1` lewat netplan |
| `.terraform.lock.hcl` | Versi dan _checksum_ _provider_ yang dikunci |

## Konfigurasi Server dengan Ansible (`ansible/`)

Semua perintah di bagian ini dijalankan dari folder `ansible/`. Inventory dibaca langsung dari `tofu output` di `infra-do/` melalui `inventory/tofu.py`, sehingga `tofu apply` harus sudah selesai.

| Host | Grup | Koneksi SSH | Role |
|---|---|---|---|
| `vps-1` | `app` | IP publik | `wait`, `dns`, `precheck`, `app`, `nginx` |
| `vps-2` | `db` | IP privat, lewat `vps-1` sebagai _jump host_ | `wait`, `postgresql` |

### Koneksi SSH

- Host key disimpan di `ansible/known_hosts` (tercantum di `.gitignore`), bukan di `~/.ssh/known_hosts`. Setiap entri menggunakan alias `droplet-<ID droplet>` (`HostKeyAlias`). DigitalOcean menggunakan ulang IP publik maupun IP privat untuk droplet baru, sehingga entri berbasis IP akan bentrok setelah droplet dibuat ulang. Dengan alias per ID, droplet baru mendapat entri baru, dan host key tetap diverifikasi selama droplet tersebut hidup.
- Keepalive SSH (`ServerAliveInterval=15`, `ServerAliveCountMax=4`) dipasang pada koneksi Ansible dan pada koneksi _jump host_ ke `vps-1`. Koneksi TCP yang putus tanpa pemberitahuan terdeteksi dalam sekitar 60 detik, lalu Ansible membuka ulang koneksi hingga 3 kali (`retries = 3`). Tanpa pengaturan ini, pengujian menunjukkan playbook bisa tertahan sekitar 17 menit di task "Gathering Facts" `vps-2` hingga TCP menyerah. Penyebab koneksi putus pada pengujian tersebut dijelaskan di bagian [Batas MTU di Jaringan Lokal](#batas-mtu-di-jaringan-lokal).

### Persiapan

1. Sesuaikan `group_vars/all.yml`:

   | Variabel | Isi |
   |---|---|
   | `app_domain` | Domain aplikasi |
   | `dns_zone` | Zona DNS di DigitalOcean yang memuat `app_domain` |
   | `dns_doctl_context` | Nama context `doctl` yang sudah login ke akun pemilik `dns_zone` (lihat `doctl auth list`) |
   | `dns_record_ttl` | TTL A record dalam detik |
   | `letsencrypt_email` | Email akun Let's Encrypt untuk notifikasi sertifikat |

   Zona DNS boleh berada di akun DigitalOcean yang berbeda dari akun tempat droplet dibuat.

2. Buat password database. Gunakan karakter heksadesimal agar aman ditulis ke file _environment_ systemd:

   ```bash
   (umask 077; openssl rand -hex 32 > .db-password)
   ```

   File `.db-password` tercantum di `.gitignore`.

3. Install _collection_ yang dibutuhkan:

   ```bash
   ansible-galaxy collection install -r requirements.yml
   ```

### Menjalankan

```bash
ansible-inventory --graph
ansible-playbook site.yml
```

Urutan playbook:

1. `wait` di kedua droplet: menunggu SSH aktif lalu menunggu cloud-init selesai (`cloud-init status --wait`). Playbook berhenti jika cloud-init berakhir dengan error. Dengan play ini, playbook bisa langsung dijalankan setelah `tofu apply` selesai.
2. `dns` (dijalankan di mesin lokal dengan `doctl`): membuat A record `app_domain` ke IP publik `vps-1`, atau memperbarui record yang sudah ada jika IP atau TTL-nya berbeda. Playbook berhenti jika ada lebih dari satu A record dengan nama yang sama.
3. `precheck` di `vps-1`: memeriksa `letsencrypt_email` dan `.db-password`, lalu menunggu hingga `app_domain` _resolve_ ke IP publik `vps-1` (maksimal 5 menit).
4. `postgresql` di `vps-2`: install PostgreSQL 16, `listen_addresses = '*'`, aturan `pg_hba.conf` untuk CIDR VPC, serta user dan database `iacdemo`.
5. `app` di `vps-1`: install Node.js dari repository Ubuntu, salin aplikasi ke `/opt/iacdemo`, jalankan `npm ci`, lalu jalankan aplikasi sebagai _service_ systemd `iacdemo` di `127.0.0.1:3000`. Task terakhir memanggil `/health`, yang menjalankan query ke PostgreSQL di IP privat `vps-2`.
6. `nginx` di `vps-1`: pasang konfigurasi HTTP untuk _challenge_ ACME, terbitkan sertifikat dengan `certbot certonly --webroot`, lalu pasang konfigurasi HTTPS dengan _redirect_ dari HTTP. Task terakhir memanggil `https://<app_domain>/health` dari mesin lokal dengan `curl --resolve` ke IP publik `vps-1`, sehingga hasilnya tidak bergantung pada cache DNS mesin lokal. Setiap percobaan dibatasi 20 detik, dengan maksimal 3 kali percobaan ulang.

Hasil pengujian dari nol, dengan `tofu apply` lalu playbook langsung dijalankan tanpa jeda:

| Langkah | Waktu |
|---|---|
| `tofu apply` | 92 detik |
| `ansible-playbook site.yml` pertama | 370 detik |
| `ansible-playbook site.yml` kedua (tanpa perubahan) | 45 detik |

Setiap play memiliki tag (`dns`, `precheck`, `db`, `app`, `nginx`) untuk menjalankan sebagian playbook, misalnya `ansible-playbook site.yml --tags db`. Play `wait` bertag `always` sehingga selalu dijalankan.

Playbook bisa dijalankan ulang. Pada percobaan kedua, semua task berstatus `ok` tanpa `changed`. Sertifikat hanya diterbitkan jika belum ada, dan perpanjangannya ditangani _timer_ systemd bawaan paket `certbot` dengan _deploy hook_ `systemctl reload nginx`.

### Verifikasi

```bash
curl -s https://iacdemo.artivisi.id/ | python3 -m json.tool
```

Respons berisi `ip_db` (IP privat `vps-2` yang dijangkau aplikasi) dan `ip_aplikasi` (IP privat `vps-1` sebagai alamat sumber koneksi).

Setelah record baru dibuat atau diubah, sebagian _resolver_ DNS masih bisa mengembalikan NXDOMAIN atau IP lama selama beberapa menit. Untuk memeriksa server tanpa bergantung pada DNS lokal:

```bash
curl -s --resolve iacdemo.artivisi.id:443:$(tofu -chdir=../infra-do output -raw vps1_public_ip) https://iacdemo.artivisi.id/
```

### Isi Folder `ansible/`

| File | Isi |
|---|---|
| `ansible.cfg` | Inventory, user `root`, opsi SSH (keepalive dan `retries`). Kegagalan inventory menghentikan Ansible |
| `requirements.yml` | _Collection_ `community.postgresql` |
| `inventory/tofu.py` | Inventory dinamis dari `tofu output -json`, termasuk opsi SSH per droplet (`HostKeyAlias`, _jump host_) |
| `known_hosts` | Host key droplet, dibuat otomatis saat koneksi pertama (tidak masuk git) |
| `group_vars/all.yml` | Domain, zona DNS, email Let's Encrypt, nama aplikasi, dan parameter database |
| `site.yml` | Playbook utama |
| `roles/wait/` | Menunggu SSH dan cloud-init |
| `roles/dns/` | A record di DigitalOcean lewat `doctl` |
| `roles/precheck/` | Pemeriksaan variabel wajib dan resolusi DNS |
| `roles/postgresql/` | Instalasi dan konfigurasi PostgreSQL |
| `roles/app/` | Aplikasi Express (`files/app/`), unit systemd, dan file _environment_ |
| `roles/nginx/` | Nginx sebagai _reverse proxy_ dan sertifikat Let's Encrypt |

## Pemecahan Masalah

### Batas MTU di Jaringan Lokal

Gejala yang muncul saat pengujian dari jaringan dengan koneksi internet PPPoE:

- Task "Gathering Facts" di `vps-2` tertahan sekitar 17 menit, lalu berakhir dengan `UNREACHABLE`.
- `curl` ke `https://iacdemo.artivisi.id` sesekali berhenti dengan `SSL connection timeout`, sekitar 1 dari 5 percobaan.

Penyebabnya adalah MTU jalur dari mesin lokal ke internet bernilai 1492 (koneksi PPPoE), sementara router tidak menyesuaikan ukuran segmen TCP (_MSS clamping_) dan pesan ICMP _fragmentation needed_ tidak sampai ke pengirim. Paket berukuran 1500 byte, misalnya sertifikat TLS atau data SSH berukuran besar, terbuang tanpa pemberitahuan sehingga koneksi tertahan.

Pemeriksaan di macOS (`-D` mengaktifkan _Don't Fragment_; ukuran payload ditambah 28 byte header sama dengan ukuran paket):

```bash
IP=$(tofu -chdir=infra-do output -raw vps1_public_ip)
ping -D -c3 -s 1472 $IP   # paket 1500 byte: gagal jika MTU jalur di bawah 1500
ping -D -c3 -s 1464 $IP   # paket 1492 byte: berhasil pada koneksi PPPoE
```

Di Linux gunakan `ping -M do -s <ukuran> $IP`.

Pilihan perbaikan:

1. Aktifkan _MSS clamping_ di router. Perbaikan ini berlaku untuk semua perangkat dan semua koneksi di jaringan tersebut.
2. Gunakan VPN WireGuard yang meneruskan trafik ke DigitalOcean. Interface WireGuard memiliki MTU 1420, sehingga ukuran segmen TCP di dalam tunnel sudah cukup kecil, dan paket UDP luarnya (1420 + 60 = 1480 byte melalui IPv4) masih di bawah 1492. Cara ini sudah diuji: 20 dari 20 _handshake_ TLS berhasil, dan siklus `tofu destroy`, `tofu apply`, serta dua kali `ansible-playbook site.yml` selesai tanpa error. Pastikan `route -n get <IP vps-1>` menunjukkan interface tunnel (`utunN` di macOS).
3. Turunkan MTU interface di mesin lokal, misalnya `sudo networksetup -setMTU Wi-Fi 1492` di macOS.
