# ==========================================
# 第一阶段：构建前端
# ==========================================
FROM --platform=$BUILDPLATFORM node:26.13.1-alpine AS frontend

# 版本在模板生成时注入
RUN npm install -g pnpm@12.21.0

WORKDIR /build/frontend

COPY frontend/package.json frontend/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile

# 文案表在仓库根的 i18n/ 下，前端与后端共用一份；构建产物会把它打进 dist。
COPY i18n/ /build/i18n/
COPY frontend/ ./
RUN pnpm build

# ==========================================
# 第二阶段：构建 Go 二进制
# ==========================================
FROM --platform=$BUILDPLATFORM golang:1.27.4-alpine AS builder

ARG TARGETOS
ARG TARGETARCH

# CGO_ENABLED=0：纯静态链接，运行时不需要 libc
ENV CGO_ENABLED=0

# Go 模块代理：默认走国内镜像（海外构建可用 --build-arg GOPROXY=https://proxy.golang.org,direct 覆盖）
ARG GOPROXY=https://goproxy.cn,direct
ENV GOPROXY=${GOPROXY}

WORKDIR /build

COPY go.* ./
RUN go mod download

COPY . .
COPY --from=frontend /build/frontend/dist ./frontend/dist

# -ldflags="-w -s"：移除调试信息与符号表，明显减小二进制
# -trimpath 从编译后的可执行文件中移除所有本地文件系统路径，以生成可复现的构建结果
RUN GOOS=${TARGETOS} GOARCH=${TARGETARCH} go build -ldflags="-w -s" -trimpath -o app.bin .

# ==========================================
# 第三阶段：运行
# ==========================================
FROM alpine:3

# Quadlet 的 HealthCmd 在容器内用 curl 检查 /livez，
# 镜像里没有 curl 健康检查就恒失败，容器会被反复判 unhealthy 后重启。
RUN apk --no-cache add ca-certificates curl tzdata

WORKDIR /app

# 运行时只有这一个二进制：前端产物已经 go:embed 进去，frontend/ 整个不进最终镜像
COPY --from=builder /build/app.bin .

VOLUME ["/data"]
EXPOSE 8080

CMD ["./app.bin"]
