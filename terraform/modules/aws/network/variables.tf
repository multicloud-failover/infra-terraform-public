variable "name_prefix" {
  type = string
}

variable "region_name" {
  type = string
}

variable "region_alias" {
  type = string
}

variable "cloud_index" {
  type = number
}

variable "region_index" {
  type = number
}

variable "az_suffixes" {
  type = list(string)
}
