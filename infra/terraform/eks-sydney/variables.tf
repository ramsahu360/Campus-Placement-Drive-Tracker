variable "aws_region" {
  description = "AWS region for the EKS cluster"
  type        = string
  default     = "ap-southeast-2"
}

variable "project_name" {
  description = "Project prefix for resource naming and tags"
  type        = string
  default     = "campus-placement"
}

variable "cluster_name" {
  description = "Amazon EKS cluster name"
  type        = string
  default     = "campus-placement-eks"
}

variable "eks_version" {
  description = "Kubernetes version for EKS control plane and addons"
  type        = string
  default     = "1.31"
}

variable "node_instance_type" {
  description = "EC2 instance type for EKS managed worker nodes"
  type        = string
  default     = "c7i-flex.large"
}

variable "node_desired_size" {
  description = "Desired number of EKS worker nodes"
  type        = number
  default     = 2
}
