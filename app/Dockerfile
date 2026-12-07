# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
FROM node:22.23.5-alpine
WORKDIR /app
COPY server.js /app/server.js
ENV WORKERS=4 PORT=3000
EXPOSE 3000
CMD ["node", "/app/server.js"]
