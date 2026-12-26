import React from 'react'
import ReactDOM from 'react-dom/client'
import './i18n'
import App from './App'
import './global.scss'
import { applyDownloadedUpdate } from './utils/appUpdate'

const rootElement: HTMLElement | null = document.getElementById('root')

if (!rootElement) {
  throw new Error('Root element not found')
}

applyDownloadedUpdate().then(restarting => {
  if (restarting) return
  ReactDOM.createRoot(rootElement).render(
    <React.StrictMode>
      <App />
    </React.StrictMode>
  )
})
