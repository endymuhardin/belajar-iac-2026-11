# belajar-iac

Konfigurasi _infrastructure as code_ untuk dua VPS di DigitalOcean. OpenTofu menangani _provisioning_ (VPC, _droplet_, firewall), sedangkan Ansible akan menangani konfigurasi di dalam VPS: Nginx dan aplikasi Express di `vps-1`, serta PostgreSQL di `vps-2`.

## Struktur Repositori

| Folder | Isi |
|---|---|
| `infra-do/` | Konfigurasi OpenTofu untuk VPC, kedua droplet, dan kedua firewall |

Folder untuk Ansible belum ada.

## Topologi

```mermaid
flowchart LR
    user([Pengguna]) -- "HTTPS ke IP publik" --> vps1
    subgraph vpc["VPC 192.168.10.0/24"]
        vps1["vps-1<br/>192.168.10.5<br/>Nginx, Express"]
        vps2["vps-2<br/>192.168.10.6<br/>PostgreSQL"]
    end
    vps1 -- "jaringan privat" --> vps2
```

| Droplet | Jaringan | Akses Masuk | IP Privat Statis |
|---|---|---|---|
| `vps-1` | Publik dan privat | SSH (22), HTTP (80), HTTPS (443), dan ICMP dari internet | `192.168.10.5` |
| `vps-2` | Privat | TCP, UDP, dan ICMP hanya dari `vps-1` | `192.168.10.6` |

Kedua droplet berada di region `sgp1`. Keduanya bisa mengakses internet melalui TCP, UDP, dan ICMP. DigitalOcean tetap memberikan IP publik ke `vps-2`, dan firewall `vps2-private-fw` menolak semua trafik masuk ke IP tersebut kecuali dari `vps-1`.

Karena `vps-2` hanya bisa diakses dari `vps-1`, koneksi SSH ke `vps-2` harus melewati `vps-1` sebagai _jump host_ (`ssh -J`).

## Prasyarat

- OpenTofu (diuji dengan v1.13.10)
- _Personal access token_ DigitalOcean dengan _scope_ _read_ dan _write_
- SSH _public key_ yang sudah terdaftar di akun DigitalOcean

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
   | `vps1_private_ip` | IP privat statis `vps-1`, harus berada di dalam `vpc_ip_range` |
   | `vps2_private_ip` | IP privat statis `vps-2`, harus berada di dalam `vpc_ip_range` |

### Menjalankan

```bash
tofu init
tofu plan
tofu apply
```

### Verifikasi

Siapkan variabel _shell_ dari _output_:

```bash
VPS1=$(tofu output -raw vps1_public_ip)
VPS2=$(tofu output -raw vps2_public_ip)
VPS2_DHCP=$(tofu output -raw vps2_private_ip_dhcp)
```

1. Periksa status cloud-init dan alamat di `eth1`. Hasil yang benar: status `done`, dan `eth1` memiliki IP dari DHCP sekaligus IP statis.

   ```bash
   ssh root@$VPS1 'cloud-init status --long; ip -4 addr show eth1'
   ssh -J root@$VPS1 root@$VPS2_DHCP 'cloud-init status --long; ip -4 addr show eth1'
   ```

   Jika status `error`, periksa `/var/log/cloud-init-output.log` di droplet tersebut.

2. Periksa firewall dari luar.

   ```bash
   nc -zv -w5 $VPS1 22     # berhasil
   nc -zv -w5 $VPS1 8080   # timeout, diblokir firewall
   nc -zv -w5 $VPS2 22     # timeout, diblokir firewall
   ```

   Pesan `refused` di port 80 dan 443 berarti firewall meneruskan paket tetapi belum ada layanan yang berjalan di port tersebut.

3. Periksa koneksi privat dari `vps-1` ke `vps-2`, baik ke IP DHCP maupun ke IP statis.

   ```bash
   ssh root@$VPS1 "ping -c3 $VPS2_DHCP; ping -c3 192.168.10.6"
   ```

4. Periksa IP statis setelah _reboot_.

   ```bash
   ssh -J root@$VPS1 root@$VPS2_DHCP reboot
   # tunggu sekitar 30 detik
   ssh root@$VPS1 'ping -c3 192.168.10.6'
   ```

### Batasan IP Statis

DigitalOcean tidak menyediakan cara untuk menentukan IP privat droplet. Atribut `ipv4_address_private` di _provider_ hanya bisa dibaca. Karena itu `cloud-init/static-private-ip.sh.tftpl` menambahkan IP statis sebagai alamat kedua di `eth1` melalui netplan, di samping IP yang diberikan DHCP VPC.

Konfigurasi ini belum diuji di droplet. Belum dipastikan apakah VPC meneruskan trafik ke alamat yang tidak dialokasikan oleh DigitalOcean. Jika langkah verifikasi 3 menunjukkan ping ke IP DHCP berhasil sementara ping ke `192.168.10.6` gagal, VPC tidak meneruskan trafik ke IP statis.

Setiap perubahan pada skrip cloud-init atau pada variabel IP statis membuat OpenTofu menghapus lalu membuat ulang droplet yang bersangkutan.

### Menghapus Resource

```bash
tofu destroy
```

Penghapusan VPC terkadang gagal dengan error `VPC has members` karena DigitalOcean belum selesai melepas droplet dari VPC. Jalankan `tofu destroy` sekali lagi.

### Isi Folder `infra-do/`

| File | Isi |
|---|---|
| `main.tf` | _Provider_, VPC, kedua droplet, dan kedua firewall |
| `variables.tf` | Deklarasi variabel |
| `terraform.tfvars` | Nilai variabel |
| `outputs.tf` | ID VPC, IP publik, dan IP privat dari DHCP |
| `cloud-init/static-private-ip.sh.tftpl` | Skrip _first boot_ untuk memasang IP statis lewat netplan |
| `.terraform.lock.hcl` | Versi dan _checksum_ _provider_ yang dikunci |
