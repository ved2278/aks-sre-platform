variable "prefix" {
  type    = string
  default = "aks-sre"
}

variable "system_vm_size" {
  type    = string
  default = "Standard_D2ds_v4" # 2 vCPU / 8 GB, 75 GiB temp disk
}

variable "user_vm_size" {
  type    = string
  default = "Standard_D4ds_v4" # 4 vCPU / 16 GB, 150 GiB temp disk
}

variable "tags" {
  type = map(string)
  default = {
    project = "aks-sre-platform"
    owner   = "ved"
    layer   = "ephemeral"
  }
}
