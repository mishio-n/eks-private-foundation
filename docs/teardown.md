# 検証終了時の削除手順

このサンプルでは、ノードだけを止めても EKS、Argo CD Capability、VPC endpoint 等の料金が続きます。検証を終了する場合は、アプリ、platform、基盤の順で削除し、Auto Mode が作成した EC2／EBS も消えたことを確認します。

**検証データ・イメージ・ログを削除する手順です。** 必要な情報は先に手元へ保存し、対象アカウントと削除 plan を確認してください。GitHub のソースと Headlamp デスクトップは削除する必要はありません。

## 1. 対象確認と state の保存

```sh
export AWS_PROFILE=eks-dev
export AWS_REGION=ap-northeast-1
aws sts get-caller-identity
kubectl --context agent-platform-dev get applications.argoproj.io -A
kubectl --context agent-platform-dev get svc,ingress,pvc -A
kubectl --context agent-platform-dev get pv
```

別用途のアプリ、LoadBalancer Service、Ingress、PVC／PV があれば、その保持・削除方法を先に決めます。LB はクラスターを消す前に Kubernetes リソース側から削除して、関連リソースの終了を待ちます。PV は reclaim policy が `Retain` ならストレージが残ることがあります。

バックアップ先は Git 管理外にし、他のユーザーが読めない権限にします。

```sh
umask 077
mkdir -p "$HOME/.local/state/eks-demo-teardown"
terraform state pull > "$HOME/.local/state/eks-demo-teardown/foundation-before.tfstate"
terraform -chdir=platform state pull > "$HOME/.local/state/eks-demo-teardown/platform-before.tfstate"
terraform -chdir=platform plan -destroy -out=teardown.tfplan
terraform plan -destroy -out=teardown.tfplan
```

保存した plan が今回の対象のみを削除することを確認します。state、plan、apply のログには環境情報や秘密情報が含まれる可能性があるため、公開しません。

## 2. アプリの同期とワークロードを止める

このサンプルの Application には削除 finalizer を付けていません。適用後に変更していないか確認します。

```sh
kubectl --context agent-platform-dev -n argocd get application gitops-demo-dev \
  -o jsonpath='{.metadata.finalizers}'
kubectl --context agent-platform-dev -n argocd delete application gitops-demo-dev
kubectl --context agent-platform-dev delete namespace gitops-demo --wait=true --timeout=180s
kubectl --context agent-platform-dev -n argocd delete secret agent-platform-dev
kubectl --context agent-platform-dev -n argocd delete appproject gitops-demo-dev
```

先に Application を削除することで、削除したアプリを自動同期が再作成することを防ぎます。Capability の削除ポリシーは `RETAIN` なので、Capability の削除だけをワークロード削除の代わりにしないでください。起動中のローカル port-forward も終了します。

## 3. ECR と platform を削除

ECR は `force_delete = false` です。イメージが残るとリポジトリ削除が失敗します。今回の検証専用リポジトリであることとイメージの内容を確認し、不要な digest を明示して削除します。

```sh
aws ecr describe-images --repository-name agent-platform-dev/gitops-demo
# DELETE_TARGET_DIGEST は確認済みの実 digest に置き換える
aws ecr batch-delete-image --repository-name agent-platform-dev/gitops-demo \
  --image-ids imageDigest=sha256:DELETE_TARGET_DIGEST
terraform -chdir=platform apply teardown.tfplan
```

イメージ削除の `failures` が空であることを確認します。platform がすべて削除されるまで次の基盤削除へ進みません。途中失敗した場合は状態を調べ、保存済み plan を使い回さず、新しい destroy plan を作って続行します。

platform の削除には Identity Center の `argocd-admins` グループと所属の消滅も含まれます。Identity Center インスタンス・個人ユーザー・CLI 認証用ロールはこの Terraform の管理対象外です。

## 4. 基盤を削除

```sh
terraform apply teardown.tfplan
terraform state list
terraform -chdir=platform state list
```

EKS、CloudWatch アドオン、ロググループ、IAM、VPC endpoint、SG、サブネット、VPC を削除します。EKS Auto Mode の管理ノードもクラスター削除に伴って終了します。EBS については `DeleteOnTermination` と実際の消滅を確認してください。

削除できない subnet／SG／VPC がある場合は ENI の所有元を確認します。CloudShell VPC 等の Terraform 管理外リソースが残っている場合、所有サービス側で終了・削除します。稼働中の ENI を一律に強制削除しないでください。

## 5. 残存課金リソースを確認

対象リージョンと事前に控えた ID／タグで範囲を絞ります。

- EKS クラスターと Capability が削除されている
- Auto Mode の EC2 が終了し、ルート／データ EBS が削除されている
- 対象 VPC の endpoint、ENI、LB、NAT Gateway が残っていない
- 検証用 ECR と CloudWatch ロググループが残っていない
- PV、snapshot、EIP、Prometheus scraper 等を別途追加していた場合、それらの課金も確認する

Auto Mode の EC2／EBS／ENI は通常の一覧に出ない場合があるため、対応する EC2 describe API では `--include-managed-resources` を指定します。Terraform state が空であることだけで、すべての関連リソースの消滅を判断しないでください。

## 6. state バケットの扱い

state バケットは Terraform の管理対象外です。残す場合は保存容量等の少額の料金が継続します。削除する場合は、**両方の destroy が完了してから**行います。

1. 削除後の state も手元へ保存します。
2. バケット内に別環境・別用途のオブジェクトがないことを確認します。
3. 必要な全バージョンを手元へ退避します。
4. 全オブジェクトバージョン、削除マーカー、未完了 multipart upload を削除します。
5. 空になったバケットを削除します。

バージョニング有効のバケットでは、通常のオブジェクト削除だけでは旧バージョンが残ります。バックアップファイルや実値を含む削除リクエスト JSON を Git に追加しないでください。

S3 backend を削除した後は Terraform がその state を読めなくなります。再構築時は先に state バケットを準備し、空の state で新規作成します。削除前の state を復元してそのまま apply しないでください。

削除済みでも、削除前の利用料金が後から請求画面に反映されることがあります。削除時刻と残存確認の結果を手元に記録しておきます。

## 参考

- [EKS クラスターの削除](https://docs.aws.amazon.com/eks/latest/userguide/delete-cluster.html)
