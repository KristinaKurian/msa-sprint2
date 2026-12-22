#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p results
MINIKUBE_PROFILE="${MINIKUBE_PROFILE:-minikube}"
KUBE_NAMESPACE="${KUBE_NAMESPACE:-default}"
k=(kubectl --context "$MINIKUBE_PROFILE" -n "$KUBE_NAMESPACE")
cp .gitlab-ci.yml results/.gitlab-ci.yml
cp helm/booking-service/values-{staging,prod}.yaml results/
"${k[@]}" rollout status deployment/booking-service --timeout=180s
{
  echo '$ kubectl get pods'
  "${k[@]}" get pods
  echo
  echo '$ kubectl get services'
  "${k[@]}" get services
} | tee results/kubectl-pods-services.txt
{
  echo '$ docker image ls'
  docker image ls
  echo
  echo '$ minikube image list'
  minikube -p "$MINIKUBE_PROFILE" image list
} | tee results/docker-minikube-images.txt
echo "[INFO] Text evidence saved in results/. Save the three actual screenshots as described in README.md."
