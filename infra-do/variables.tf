variable "ssh_key_name" {
  description = "Nama SSH Key yang terdaftar di akun DigitalOcean"
  type        = string
}

variable "region" {
  description = "Region DigitalOcean"
  type        = string
}

variable "droplet_size" {
  description = "Ukuran Droplet untuk VPS 1 dan VPS 2"
  type        = string
}

variable "vpc_ip_range" {
  description = "CIDR blok untuk Private Network (VPC)"
  type        = string
}

variable "vps1_private_ip" {
  description = "IP privat statis VPS 1 di eth1"
  type        = string
}

variable "vps2_private_ip" {
  description = "IP privat statis VPS 2 di eth1"
  type        = string
}

variable "vps2_nameservers" {
  description = "DNS resolver untuk VPS 2 (VPS 2 tidak memiliki interface publik)"
  type        = list(string)
}
