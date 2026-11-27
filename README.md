# belajar-iac

Konfigurasi _infrastructure as code_ untuk dua VPS di DigitalOcean. OpenTofu menangani _provisioning_ (VPC, _droplet_, firewall), sedangkan Ansible akan menangani konfigurasi di dalam VPS: Nginx dan aplikasi Express di `vps-1`, serta PostgreSQL di `vps-2`.

## Struktur Repositori

| Folder | Isi |
|---|---|
| `infra-do/` | Konfigurasi OpenTofu untuk VPC, kedua droplet, dan kedua firewall |

Folder untuk Ansible belum ada.

## Topologi

![Diagram topologi case study](docs/topologi-case-study.png)

```mermaid
flowchart LR
    user([Pengguna]) -- "HTTPS ke IP publik" --> vps1
    subgraph vpc["VPC 192.168.10.0/24"]
        vps1["vps-1<br/>192.168.10.5<br/>Nginx, Express"]
        vps2["vps-2<br/>192.168.10.6<br/>PostgreSQL"]
    end
    vps1 -- "jaringan privat" --> vps2
    vps2 -. "internet lewat NAT di vps-1" .-> vps1
```

| Droplet | Jaringan | Akses Masuk | IP Privat Statis |
|---|---|---|---|
| `vps-1` | Publik dan privat | SSH (22), HTTP (80), HTTPS (443), dan ICMP dari internet; TCP dan UDP dari `vps-2` | `192.168.10.5` |
| `vps-2` | Privat, tanpa IP publik | TCP, UDP, dan ICMP hanya dari `vps-1` | `192.168.10.6` |

Kedua droplet berada di region `sgp1`. `vps-2` dibuat dengan `public_networking = false` sehingga tidak memiliki interface maupun IP publik. Trafik `vps-2` ke internet, misalnya untuk `apt install`, keluar lewat `vps-1`: default route `vps-2` mengarah ke IP privat DHCP `vps-1`, lalu `vps-1` meneruskan trafik tersebut dengan NAT (`iptables` MASQUERADE). Akibatnya `vps-2` tidak bisa mengakses internet ketika `vps-1` mati.

Koneksi SSH ke `vps-2` harus melewati `vps-1` sebagai _jump host_ (`ssh -J`).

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
   | `vps2_nameservers` | DNS resolver untuk `vps-2`, misalnya resolver DigitalOcean `67.207.67.2` dan `67.207.67.3` |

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
VPS2_DHCP=$(tofu output -raw vps2_private_ip_dhcp)
```

1. Periksa status cloud-init dan alamat IP. Hasil yang benar: status `done`, dan interface VPC memiliki IP dari DHCP sekaligus IP statis. Di `vps-1` interface VPC bernama `eth1`; di `vps-2` nama interface-nya terlihat di output `ip -4 addr`.

   ```bash
   ssh root@$VPS1 'cloud-init status --long; ip -4 addr'
   ssh -J root@$VPS1 root@$VPS2_DHCP 'cloud-init status --long; ip -4 addr; ip -4 route'
   ```

   Jika status `error`, periksa `/var/log/cloud-init-output.log` di droplet tersebut. Skrip cloud-init mencetak baris `ERROR:` untuk pemeriksaan yang gagal.

2. Periksa firewall `vps-1` dari luar.

   ```bash
   nc -zv -w5 $VPS1 22     # berhasil
   nc -zv -w5 $VPS1 8080   # timeout, diblokir firewall
   ```

   Pesan `refused` di port 80 dan 443 berarti firewall meneruskan paket tetapi belum ada layanan yang berjalan di port tersebut.

3. Periksa koneksi privat dari `vps-1` ke `vps-2`, baik ke IP DHCP maupun ke IP statis.

   ```bash
   ssh root@$VPS1 "ping -c3 $VPS2_DHCP; ping -c3 192.168.10.6"
   ```

4. Periksa akses internet `vps-2` lewat NAT di `vps-1`.

   ```bash
   ssh -J root@$VPS1 root@$VPS2_DHCP 'ping -c3 1.1.1.1; getent hosts archive.ubuntu.com; apt-get update'
   ```

5. Periksa IP statis dan NAT setelah _reboot_.

   ```bash
   ssh root@$VPS1 reboot
   ssh -J root@$VPS1 root@$VPS2_DHCP reboot
   # tunggu sekitar 30 detik
   ssh root@$VPS1 'ping -c3 192.168.10.6; systemctl is-active vpc-nat.service'
   ssh -J root@$VPS1 root@$VPS2_DHCP 'ping -c3 1.1.1.1'
   ```

### Batasan IP Statis

DigitalOcean tidak menyediakan cara untuk menentukan IP privat droplet. Atribut `ipv4_address_private` di _provider_ hanya bisa dibaca. Karena itu skrip cloud-init menambahkan IP statis sebagai alamat kedua di interface VPC melalui netplan, di samping IP yang diberikan DHCP VPC.

DHCP VPC memberikan alamat secara berurutan mulai dari `.2`, sehingga `vps-1` dan `vps-2` biasanya mendapat `192.168.10.2` dan `192.168.10.3`. Web panel DigitalOcean, API, serta _output_ `vps*_private_ip_dhcp` hanya menampilkan alamat DHCP tersebut. IP statis `.5` dan `.6` hanya terlihat dari dalam droplet melalui `ip -4 addr`.

Default route `vps-2` mengarah ke IP DHCP `vps-1`, karena alamat ini dialokasikan oleh DigitalOcean dan pasti diteruskan oleh VPC.

Konfigurasi IP statis ini belum diuji di droplet. Belum dipastikan apakah VPC meneruskan trafik ke alamat yang tidak dialokasikan oleh DigitalOcean. Jika langkah verifikasi 3 menunjukkan ping ke IP DHCP berhasil sementara ping ke `192.168.10.6` gagal, VPC tidak meneruskan trafik ke IP statis.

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
| `outputs.tf` | ID VPC, IP publik `vps-1`, dan IP privat dari DHCP |
| `cloud-init/vps1.sh.tftpl` | Skrip _first boot_ `vps-1`: IP statis lewat netplan, IP forwarding, dan NAT lewat _service_ systemd `vpc-nat` |
| `cloud-init/vps2.sh.tftpl` | Skrip _first boot_ `vps-2`: IP statis, default route ke `vps-1`, dan DNS resolver lewat netplan |
| `.terraform.lock.hcl` | Versi dan _checksum_ _provider_ yang dikunci |
