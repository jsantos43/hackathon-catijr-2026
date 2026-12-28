import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

const API = 'http://localhost:3333'

// https://vite.dev/config/
export default defineConfig({
  // Caminho do site. A imagem de produção usa um marcador, trocado pelo BASE_PATH ao iniciar.
  base: process.env.VITE_BASE_PATH ?? '/',
  plugins: [react()],
  server: {
    port: 5173,
    // Em dev o Vite faz o papel do nginx: site, API e fotos na mesma origem.
    proxy: {
      '/api': { target: API, ws: true, rewrite: (path) => path.replace(/^\/api/, '') },
      '/uploads': API,
    },
  },
})
