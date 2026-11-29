# Headlamp デスクトップから EKS を確認

Headlamp を PC にインストールし、手元の kubeconfig と AWS CLI 認証で EKS に接続します。クラスターへ Headlamp の Pod や RBAC を追加する必要はありません。Headlamp の画面を見るための port-forward も不要です。

## 前提

- EKS の public API を自分の接続元 IPv4 `/32` に許可していること。private API のみの場合は VPN 等で到達できること
- AWS CLI の作業用プロファイル `eks-dev` で認証できること
- その IAM ロールに EKS Access Entry 等で Kubernetes へのアクセスが許可されていること
- AWS CLI と kubectl が手元で利用できること

Headlamp の操作権限は接続する IAM ロールに従います。基盤サンプルの管理ロールを使う場合は管理操作も可能です。

## インストールと専用 kubeconfig

macOS の例です。検証では Headlamp 0.46.0 を使用しました。

```sh
brew install --cask headlamp
aws --profile eks-dev sts get-caller-identity

umask 077
mkdir -p "$HOME/.kube"
aws --profile eks-dev eks update-kubeconfig \
  --region ap-northeast-1 --name agent-platform-dev --alias agent-platform-dev \
  --kubeconfig "$HOME/.kube/headlamp-eks-dev.yaml"
chmod 600 "$HOME/.kube/headlamp-eks-dev.yaml"
```

プロファイル・リージョン・クラスター名は自分の環境に合わせます。専用ファイルにすることで既存の `~/.kube/config` と分けて管理できます。

GUI アプリが AWS CLI を見つけられるよう、`command -v aws` でパスを確認し、生成した kubeconfig の `users[].user.exec.command` をその絶対パスに変更します。Apple Silicon の Homebrew では通常 `/opt/homebrew/bin/aws` です。生成済みの `exec.args` と `exec.env` は保持し、`AWS_PROFILE` が作業用プロファイルであることを確認してください。

認証は kubeconfig の exec から `aws eks get-token` を呼び出します。固定の bearer token、AWS アクセスキー、パスワードを kubeconfig に追加する必要はありません。

```sh
kubectl --kubeconfig "$HOME/.kube/headlamp-eks-dev.yaml" \
  --context agent-platform-dev --request-timeout=15s get pods -n gitops-demo
```

## Headlamp に登録

1. アプリケーションから Headlamp を起動します。
2. 「クラスターの追加」→「KubeConfig から読み込む」を開きます。
3. 専用 kubeconfig を選択します。macOS のファイル選択では `Command+Shift+G` で `~/.kube/headlamp-eks-dev.yaml` を指定できます。
4. `agent-platform-dev` を選び、「次へ」→「完了」で登録します。
5. クラスターを開き、「ワークロード → ポッド」で `gitops-demo` の Pod が Running／Ready 1/1 であることを確認します。

Headlamp は YAML と JSON 形式の kubeconfig を読み込めます。専用 JSON kubeconfig を登録した検証環境でも、同じ IAM ロールによる接続と Pod 一覧を確認しています。

AWS 認証の期限が切れたら、プロファイルに対応する方法で再ログインして再接続します。接続元 IP が変わったら、基盤の `public_access_cidrs` を更新して適用します。既存 kubeconfig の別クラスターが一覧に出る場合は、今回登録した `agent-platform-dev` を選びます。

kubeconfig、AWS 認証キャッシュ、Headlamp のローカル保存データ、実環境の識別子が写ったスクリーンショットは Git に公開しません。

## 参考

- [Headlamp の macOS インストール](https://headlamp.dev/docs/latest/installation/desktop/mac-installation/)
- [Headlamp と kubeconfig](https://headlamp.dev/docs/latest/installation/desktop/)
- [EKS の kubeconfig と認証](https://docs.aws.amazon.com/eks/latest/userguide/create-kubeconfig.html)
