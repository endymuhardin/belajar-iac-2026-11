terraform {
  required_version = ">= 1.0.0"
  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.0"
    }
  }
}

# file() gagal dengan error jika .do-token tidak ada
provider "digitalocean" {
  token = trimspace(file("${path.module}/.do-token"))
}

data "digitalocean_ssh_key" "default" {
  name = var.ssh_key_name
}

locals {
  vpc_prefix_len = split("/", var.vpc_ip_range)[1]
}

# ==============================================================================
# 1. PRIVATE NETWORK (VPC 192.168.10.0/24)
# ==============================================================================
resource "digitalocean_vpc" "private_net" {
  name     = "case-study-private-vpc"
  region   = var.region
  ip_range = var.vpc_ip_range
}

# ==============================================================================
# 2. VPS / DROPLETS
# ==============================================================================
# VPS 1: Memiliki Public IP + terhubung ke Private Network (192.168.10.5)
resource "digitalocean_droplet" "vps1" {
  image    = "ubuntu-24-04-x64"
  name     = "vps-1"
  region   = var.region
  size     = var.droplet_size
  vpc_uuid = digitalocean_vpc.private_net.id
  ssh_keys = [data.digitalocean_ssh_key.default.id]

  user_data = templatefile("${path.module}/cloud-init/static-private-ip.sh.tftpl", {
    private_ip = var.vps1_private_ip
    prefix_len = local.vpc_prefix_len
  })
}

# VPS 2: Terhubung ke Private Network (192.168.10.6), akses publik diblokir lewat Firewall
resource "digitalocean_droplet" "vps2" {
  image    = "ubuntu-24-04-x64"
  name     = "vps-2"
  region   = var.region
  size     = var.droplet_size
  vpc_uuid = digitalocean_vpc.private_net.id
  ssh_keys = [data.digitalocean_ssh_key.default.id]

  user_data = templatefile("${path.module}/cloud-init/static-private-ip.sh.tftpl", {
    private_ip = var.vps2_private_ip
    prefix_len = local.vpc_prefix_len
  })
}

# ==============================================================================
# 3. FIREWALL (PUBLIC vs PRIVATE ACCESS)
# ==============================================================================
# VPS 1: Buka SSH (22), HTTP (80), HTTPS (443), dan ICMP dari publik
resource "digitalocean_firewall" "vps1_fw" {
  name        = "vps1-public-fw"
  droplet_ids = [digitalocean_droplet.vps1.id]

  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "tcp"
    port_range       = "80"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "tcp"
    port_range       = "443"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "icmp"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "all"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "all"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}

# VPS 2: Tutup akses publik; hanya izinkan trafik dari VPS 1 di jaringan privat
resource "digitalocean_firewall" "vps2_fw" {
  name        = "vps2-private-fw"
  droplet_ids = [digitalocean_droplet.vps2.id]

  inbound_rule {
    protocol           = "tcp"
    port_range         = "all"
    source_droplet_ids = [digitalocean_droplet.vps1.id]
  }

  inbound_rule {
    protocol           = "udp"
    port_range         = "all"
    source_droplet_ids = [digitalocean_droplet.vps1.id]
  }

  inbound_rule {
    protocol           = "icmp"
    source_droplet_ids = [digitalocean_droplet.vps1.id]
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "all"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "all"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}
