variable "location" {
  type    = string
  default = "centralindia"
}

variable "prefix" {
  type    = string
  default = "aks-sre"
}

variable "tags" {
  type = map(string)
  default = {
    project = "aks-sre-platform"
    owner   = "ved"
    layer   = "persistent"
  }
}

# Public GitHub identifiers (not secrets), as they appear in the Actions OIDC token's subject claim
variable "github_owner" {
  type    = string
  default = "ved2278"
}

variable "github_owner_id" {
  type    = string
  default = "321864148"
}

variable "github_repo_name" {
  type    = string
  default = "aks-sre-platform"
}

variable "github_repo_id" {
  type    = string
  default = "1506710090"
}
