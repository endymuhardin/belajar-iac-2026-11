output "vpc_id" {
  description = "ID Private Network (VPC)"
  value       = digitalocean_vpc.private_net.id
}

output "vps1_public_ip" {
  description = "Public IP untuk akses HTTPS/SSH ke VPS 1"
  value       = digitalocean_droplet.vps1.ipv4_address
}

output "vps2_public_ip" {
  description = "Public IP VPS 2 (harus terblokir firewall, untuk verifikasi)"
  value       = digitalocean_droplet.vps2.ipv4_address
}

output "vps1_private_ip_dhcp" {
  description = "Private IP bawaan DHCP VPS 1"
  value       = digitalocean_droplet.vps1.ipv4_address_private
}

output "vps2_private_ip_dhcp" {
  description = "Private IP bawaan DHCP VPS 2"
  value       = digitalocean_droplet.vps2.ipv4_address_private
}
