---
# v1.14 rejects EtcdMemberConfig and v1.15 rejects cluster.etcd; drop the else
# branch once talos0 runs v1.15.
# advertisedSubnets: same reason as the kubelet pin in all/08, keep etcd on VLAN 42.
{{ if semverCompare ">= 1.15.0-0" (.Node.RuntimeData.TalosVersion | default .TalosVersion) -}}
apiVersion: v1alpha1
kind: EtcdMemberConfig
advertisedSubnets:
  - 10.0.42.0/24
extraArgs:
  listen-metrics-urls: http://0.0.0.0:2381
{{- else -}}
cluster:
  etcd:
    advertisedSubnets:
      - 10.0.42.0/24
    extraArgs:
      listen-metrics-urls: http://0.0.0.0:2381
{{- end }}
