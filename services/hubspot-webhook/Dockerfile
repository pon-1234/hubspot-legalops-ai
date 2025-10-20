FROM node:20.11-slim AS builder

WORKDIR /workspace

COPY package.json ./
COPY tsconfig.json ./
COPY .eslintrc.cjs ./

RUN npm install

COPY src ./src

RUN npm run build

FROM node:20.11-slim AS runner

ENV NODE_ENV=production
WORKDIR /app

COPY package.json ./
RUN npm install --omit=dev

COPY --from=builder /workspace/dist ./dist

CMD ["node", "dist/index.js"]
