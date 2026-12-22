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
