# GitOps 検証アプリ

このディレクトリの `apps/` と `images/` を、自分の GitOps リポジトリのルートへコピーします。運用する GitOps リポジトリは非公開を想定しています。公開用の基盤リポジトリと分けることで、ECR の実アカウント ID や実環境の設定を公開せず運用できます。

platform の `gitops_repository` をその `owner/repository` に設定し、CodeConnections をそのリポジトリに認可してください。Application が参照するパスの初期値は `apps/gitops-demo/overlays/dev`、ブランチは `main` です。

## イメージを Private ECR に登録

`images/Dockerfile` は Alpine ベースの NGINX イメージです。ベース digest と NGINX バージョンは検証時の値を固定していますが、`apk upgrade` による依存パッケージはビルド時点で解決されます。同一のビルド結果を保証するものではありません。新しくビルドしたイメージのスキャン結果と動作を確認し、その ECR digest を GitOps に固定します。

インターネットに接続できる開発端末で実行します。以下は公開用基盤リポジトリのルートからの例です。

```sh
export AWS_PROFILE=eks-dev
export AWS_REGION=ap-northeast-1
ECR_REPO_URI=$(terraform -chdir=platform output -raw gitops_demo_ecr_url)
ECR_REGISTRY=${ECR_REPO_URI%%/*}
ECR_REPO_NAME=${ECR_REPO_URI#*/}
RELEASE_TAG=demo-v1

aws ecr get-login-password --region "$AWS_REGION" |
  docker login --username AWS --password-stdin "$ECR_REGISTRY"
docker build --platform linux/amd64 --provenance=false \
  -t "$ECR_REPO_URI:$RELEASE_TAG" -f gitops/images/Dockerfile gitops/images
docker push "$ECR_REPO_URI:$RELEASE_TAG"
aws ecr wait image-scan-complete --region "$AWS_REGION" \
  --repository-name "$ECR_REPO_NAME" --image-id "imageTag=$RELEASE_TAG"
aws ecr describe-image-scan-findings --region "$AWS_REGION" \
  --repository-name "$ECR_REPO_NAME" --image-id "imageTag=$RELEASE_TAG" \
  --query 'imageScanFindings.findingSeverityCounts'
aws ecr describe-images --region "$AWS_REGION" \
  --repository-name "$ECR_REPO_NAME" --image-ids "imageTag=$RELEASE_TAG" \
  --query 'imageDetails[0].imageDigest' --output text
```

immutable タグなので、再ビルドする場合は新しい `RELEASE_TAG` を指定します。上記の待機コマンドは basic scanning を前提にしています。アカウント側で enhanced scanning を利用している場合は、そのスキャン結果を確認してください。

**コピー先の非公開 GitOps リポジトリ**で `apps/gitops-demo/overlays/dev/kustomization.yaml` を編集します。

- `newName`: 自分の ECR リポジトリ URI
- `digest`: 直前の `describe-images` で得た `sha256:...`

公開サンプルのアカウント ID と全ゼロ digest はダミーです。そのままでは pull できません。新しい digest のマニフェストを `kubectl kustomize apps/gitops-demo/overlays/dev` で確認し、コピー先の main ブランチへ commit／push します。初回は [platform の手順](../platform/README.md)で Application を登録します。以降の変更は Argo CD が自動同期します。

## ワークロード

Deployment は1レプリカ、UID/GID 101、root filesystem 読み取り専用、capabilities 全削除、ServiceAccount トークンの自動マウント無効、`/tmp` のみ書き込み可能です。コンテナは8080番、Service は ClusterIP の80番です。`/healthz` に readiness／liveness probe を設定しています。

アプリの Deployment／Service を手元から apply する必要はありません。ブラウザ確認は基盤 README の port-forward 手順を使います。`index.txt` を更新して push すると、ConfigMap のハッシュ変更により Deployment が更新されます。
