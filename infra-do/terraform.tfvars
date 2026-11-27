ssh_key_name     = "Laptop Endy" # Ganti dengan nama SSH Key di akun DigitalOcean Anda
region           = "sgp1"
droplet_size     = "s-1vcpu-1gb"
vpc_ip_range     = "192.168.10.0/24"
vps1_private_ip  = "192.168.10.5"
vps2_private_ip  = "192.168.10.6"
vps2_nameservers = ["67.207.67.2", "67.207.67.3"] # Resolver DigitalOcean
