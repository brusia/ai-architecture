# Namespace'ы рабочих нагрузок. По умолчанию выключены (manage_k8s_resources=false),
# чтобы офлайн-plan не требовал живого кластера. Против реального кластера:
#   terraform plan -var=manage_k8s_resources=true \
#     -var=kubernetes_host=<endpoint> -var=kubernetes_ca_cert=<PEM>

resource "kubernetes_namespace" "this" {
  for_each = var.manage_k8s_resources ? local.k8s_namespaces : toset([])

  metadata {
    name = each.value
    labels = merge(local.common_labels, {
      "eai.internal/purpose" = each.value
    })
  }
}
