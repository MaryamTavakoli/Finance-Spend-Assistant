import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

// https://vite.dev/config/
export default defineConfig({
  plugins: [react()],
  // While developing (npm run dev, port 5173): forward /summary and /ask to FastAPI on port 8000.
  // The page then never needs to know the backend's address.
  server: {
    proxy: {
      "/summary": "http://localhost:8000",
      "/ask": "http://localhost:8000",
    },
  },
})
