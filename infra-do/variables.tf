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
