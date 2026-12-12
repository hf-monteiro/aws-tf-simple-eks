variable "cluster-name" {
  type        = string
  description = "The name of the K8s cluster to create"
  default     = "eks-cluster"
}

variable "env" {
  type        = string
  description = "The name of the environment"
  default     = "dev"
}

variable "cidr" {
  type        = string
  description = "The CIDR for the VPC"
  default     = "172.55.0.0/16"
}

variable "vpc-name" {
  type        = string
  description = "The name of the VPC"
  default     = "eks-cluster"
}

variable "k8s" {
  type        = bool
  description = "Whether or not we will be running K8s in this vpc"
  default     = true
}

variable "mysql-dbs" {
  type = map(object({
    service        = string,
    engine-version = string,
    database-name  = string,
    snapshot-mode  = bool,
    snapshot-id    = optional(string, null),
    instance-class = string
  }))
}
