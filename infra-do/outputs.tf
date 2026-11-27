output "vpc_id" {
  description = "ID Private Network (VPC)"
  value       = digitalocean_vpc.private_net.id
}

output "vps1_public_ip" {
  description = "Public IP untuk akses HTTPS/SSH ke VPS 1"
  value       = digitalocean_droplet.vps1.ipv4_address
}

output "vps1_private_ip" {
  description = "IP privat VPS 1 (dialokasikan DigitalOcean)"
  value       = digitalocean_droplet.vps1.ipv4_address_private
}

output "vps2_private_ip" {
  description = "IP privat VPS 2 (dialokasikan DigitalOcean)"
  value       = digitalocean_droplet.vps2.ipv4_address_private
}

# Dibaca oleh inventory Ansible (ansible/inventory/tofu.py)
output "vpc_ip_range" {
  description = "CIDR VPC"
  value       = digitalocean_vpc.private_net.ip_range
}

# ID droplet digunakan inventory Ansible sebagai alias host key SSH,
# karena IP bisa digunakan ulang oleh droplet lain setelah dibuat ulang.
output "vps1_id" {
  description = "ID droplet VPS 1"
  value       = digitalocean_droplet.vps1.id
}

output "vps2_id" {
  description = "ID droplet VPS 2"
  value       = digitalocean_droplet.vps2.id
}
