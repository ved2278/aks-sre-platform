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

variable "enable_llm_pool" {
  description = "Add a dedicated node pool for model serving (Project 2). Set TF_VAR_enable_llm_pool=true for LLM sessions."
  type        = bool
  default     = false
}

variable "llm_vm_size" {
  type    = string
  default = "Standard_D4ds_v4" # 4 vCPU / 16 GB; system 2 + apps 4 + llm 4 = the 10-vCPU trial quota
}
