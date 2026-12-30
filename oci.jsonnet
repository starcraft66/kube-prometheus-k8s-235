// The two-node OKE cluster
local common = import 'lib/common.libsonnet';
local mixins = import 'lib/mixins.libsonnet';
local render = import 'lib/render.libsonnet';

local dashboards = [mixins.coredns, mixins.argocd, mixins.envoy, mixins.certManager];

local kp = function(domain)
  common(domain, { name: 'envoy', namespace: 'envoy-gateway' }, dashboards) +
  {
    // Lets the blackbox exporter ping without extra capabilities
    blackboxExporter+: {
      deployment+: { spec+: { template+: { spec+: { securityContext+: {
        sysctls: [{ name: 'net.ipv4.ping_group_range', value: '0 2147483647' }],
      } } } } },
    },

    values+:: {
      alertmanager+: { replicas: 1 },
      prometheus+: { replicas: 1 },
      prometheusAdapter+: { replicas: 1 },
      blackboxExporter+: {
        modules+: {
          icmp: { prober: 'icmp', icmp: { preferred_ip_protocol: 'ip4' } },
          tcp_tls: { prober: 'tcp', tcp: { tls: true, preferred_ip_protocol: 'ip4' } },
          smtp_banner: {
            prober: 'tcp',
            tcp: {
              preferred_ip_protocol: 'ip4',
              query_response: [{ expect: '^220 ' }, { send: 'QUIT' }],
            },
          },
        },
      },
      grafana+: {
        config+: {
          sections+: {
            'auth.google': {
              enabled: true,
              allow_sign_up: true,
              scopes: 'openid email profile',
              role_attribution_path: @"email == 'starcraft66@gmail.com' && 'Admin'",
              role_attribution_strict: true,
            },
          },
        },
      },
    },

    // Oracle runs the control plane, so there is nothing to scrape or alert on
    kubernetesControlPlane+: {
      serviceMonitorKubeScheduler:: super.serviceMonitorKubeScheduler,
      serviceMonitorKubeControllerManager:: super.serviceMonitorKubeControllerManager,
      prometheusRule+: (import 'lib/filter-alerts.libsonnet')(['KubeSchedulerDown', 'KubeControllerManagerDown']),
    },

    // One replica each: a disruption budget would block draining a node
    alertmanager+: { podDisruptionBudget:: super.podDisruptionBudget },
    prometheusAdapter+: { podDisruptionBudget:: super.podDisruptionBudget },
    prometheus+: {
      podDisruptionBudget:: super.podDisruptionBudget,
      prometheus+: {
        spec+: {
          retention: '30d',
          storage: {
            volumeClaimTemplate: {
              apiVersion: 'v1',
              kind: 'PersistentVolumeClaim',
              spec: {
                accessModes: ['ReadWriteOnce'],
                storageClassName: 'longhorn',
                resources: { requests: { storage: '5Gi' } },
              },
            },
          },
        },
      },
    },
  };

function(domain)
  local kpd = kp(domain);
  render.withKustomization(
    render.core(kpd) +
    render.mixinRules({ argocd: mixins.argocd, 'cert-manager': mixins.certManager })
  )
