variable "name" {
  type        = string
  description = "Name for the CloudMap namespace"
}

variable "vpc_id" {
  type = string
}

variable "todo_service_name" {
  type        = string
  description = "Service name for todo-service in CloudMap"
  default     = "todo-service"
}

variable "tags" {
  type        = map(string)
  description = "Tags for the resource"
}
