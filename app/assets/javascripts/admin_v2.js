(() => {
  const init = () => {
    if (document.body.dataset.appSurface !== "admin-v2") return
    if (document.body.dataset.v2Initialized === "true") return
    document.body.dataset.v2Initialized = "true"
    const syncTheme = () => {
      const light = document.documentElement.dataset.theme !== "dark"
      const control = document.querySelector('[data-v2-action="theme"]')
      if (!control) return
      control.querySelector("span").textContent = light ? "Modo oscuro" : "Modo claro"
      control.querySelector("use").setAttribute("href", light ? "#ic-Moon" : "#ic-Sun")
    }
    syncTheme()
    if (window.RutaHoyV2ThemeListener) document.removeEventListener("rutahoy:theme-changed", window.RutaHoyV2ThemeListener)
    window.RutaHoyV2ThemeListener = syncTheme
    document.addEventListener("rutahoy:theme-changed", syncTheme)
    document.querySelector('[data-v2-action="theme"]')?.addEventListener("click", () => {
      const next = document.documentElement.dataset.theme === "dark" ? "light" : "dark"
      window.RutaHoyTheme.set(next)
    })
    document.querySelector('[data-v2-action="collapse"]')?.addEventListener("click", event => {
      document.body.classList.toggle("slim")
      const slim = document.body.classList.contains("slim")
      event.currentTarget.querySelector("use").setAttribute("href", slim ? "#ic-PanelLeftOpen" : "#ic-PanelLeftClose")
      event.currentTarget.title = slim ? "Expandir menú" : "Contraer menú"
      event.currentTarget.setAttribute("aria-label", event.currentTarget.title)
    })
    document.querySelector('[data-v2-action="calendar"]')?.addEventListener("click", event => {
      const date = event.currentTarget.dataset.v2Date
      const dialog = document.querySelector('#modal')
      dialog.className = ''
      dialog.innerHTML = `<form id="dateForm"><div class="modhead between"><h2 id="modtitle">Fecha de reparto</h2><button class="icon" type="button" data-v2-dialog-close aria-label="Cerrar" title="Cerrar"><svg class="ic" width="18" height="18" aria-hidden="true"><use href="#ic-X"></use></svg></button></div><div class="modbody"><div class="bad" data-error hidden role="alert"></div><label class="field"><span>Elegí una fecha</span><input type="date" name="date" value="${date}" required min="2020-01-01" max="2099-12-31"></label></div><div class="modfoot"><button type="button" class="ghost" data-v2-dialog-close>Cancelar</button><button class="primary" type="submit">Ir a la fecha</button></div></form>`
      dialog.showModal()
      dialog.querySelector('[name="date"]').focus()
      dialog.querySelectorAll('[data-v2-dialog-close]').forEach(button => button.addEventListener('click', () => dialog.close()))
      dialog.querySelector('form').addEventListener('submit', submit => {
        submit.preventDefault()
        const url = new URL(location.href)
        url.searchParams.set('date', dialog.querySelector('[name="date"]').value)
        location.assign(url)
      })
    })
    const showTemplateDialog = (title, inside, foot = '') => {
      const dialog = document.querySelector('#modal')
      dialog.className = ''
      dialog.innerHTML = `<form id="boxmodal" autocomplete="off"><div class="modhead between"><h2 id="modtitle">${title}</h2><button type="button" class="icon" aria-label="Cerrar" title="Cerrar" data-v2-dialog-close><svg class="ic" width="18" height="18" aria-hidden="true"><use href="#ic-X"></use></svg></button></div><div class="modbody"><div class="bad" data-error hidden role="alert"></div>${inside}</div>${foot ? `<div class="modfoot">${foot}</div>` : ''}</form>`
      dialog.querySelector('[data-v2-dialog-close]').addEventListener('click', () => dialog.close())
      if (!dialog.open) dialog.showModal()
      dialog.querySelector('[data-v2-dialog-close]').focus({ preventScroll: true })
      return dialog
    }
    const showHelp = () => {
      const items = [
        ['driver', 'Users', '1. Creá un conductor', 'Solo necesitás su nombre para probar.'],
        ['client', 'Store', '2. Agregá clientes', 'Elegí el tipo de visita, los días y los horarios.'],
        ['plan', 'Route', '3. Prepará una ruta', 'Elegí el día y el conductor. Marcá clientes en la lista o el mapa.'],
        ['week', 'CalendarDays', '4. Revisá la semana siguiente', 'Las rutas semanales quedan en borrador hasta que las publiques.']
      ]
      const slots = items.map(([action, icon, label, detail]) => `<button type="button" class="slot" data-v2-help="${action}"><span class="pic"><svg class="ic" width="19" height="19" aria-hidden="true"><use href="#ic-${icon}"></use></svg></span><span class="rowtext"><b>${label}</b><small>${detail}</small></span><svg class="ic" width="17" height="17" aria-hidden="true"><use href="#ic-ChevronRight"></use></svg></button>`).join('')
      const examples = document.querySelector('[data-v2-action="examples"]') ? '<button type="button" class="subtle" data-v2-help="examples"><svg class="ic" width="17" height="17" aria-hidden="true"><use href="#ic-CirclePlay"></use></svg>Empezar de cero o cargar ejemplos</button>' : ''
      const dialog = showTemplateDialog('Organizá tu primera semana', slots + examples, '<button type="button" class="primary" data-v2-dialog-close>Entendido</button>')
      dialog.querySelector('.modfoot [data-v2-dialog-close]').addEventListener('click', () => dialog.close())
      dialog.querySelectorAll('[data-v2-help]').forEach(button => button.addEventListener('click', () => {
        const action = button.dataset.v2Help
        dialog.close()
        if (action === 'examples') document.querySelector('[data-v2-action="examples"]')?.click()
        else if (action === 'week') {
          const url = new URL(document.querySelector('#v2-tools-menu').dataset.planUrl, location.origin)
          url.searchParams.delete('quick_stop')
          const date = new Date(`${url.searchParams.get('date')}T12:00:00Z`)
          date.setUTCDate(date.getUTCDate() + 7)
          url.searchParams.set('date', date.toISOString().slice(0, 10))
          location.assign(url)
        } else location.assign(action === 'driver' ? document.querySelector('#v2-tools-menu').dataset.driverUrl :
          action === 'client' ? document.querySelector('#v2-tools-menu').dataset.customerUrl :
            document.querySelector('#v2-tools-menu').dataset.planUrl.replace(/[?&]quick_stop=1/, ''))
      }))
    }
    const showTools = () => {
      const template = document.querySelector('#v2-tools-menu')
      const dialog = showTemplateDialog('Más opciones', template.innerHTML)
      dialog.querySelectorAll('[data-v2-tool]').forEach(button => button.addEventListener('click', () => {
        const action = button.dataset.v2Tool
        dialog.close()
        if (action === 'examples') document.querySelector('[data-v2-action="examples"]')?.click()
        else if (action === 'help') showHelp()
        else if (action === 'extra' && document.querySelector('.v2-planning')) document.querySelector('[data-action="daily-planning#openQuickStop"]')?.click()
        else location.assign(action === 'usual' ? template.dataset.weeklyUrl :
          action === 'extra' ? template.dataset.planUrl :
            action === 'client' ? template.dataset.customerUrl : template.dataset.driverUrl)
      }))
    }
    document.querySelector('[data-v2-action="menu"]')?.addEventListener("click", () => {
      const dialog = showTemplateDialog('RutaHoy', document.querySelector('#v2-mobile-menu').innerHTML)
      dialog.querySelector('[data-v2-menu-action="theme"]').addEventListener('click', () => {
        dialog.close()
        document.querySelector('[data-v2-action="theme"]')?.click()
      })
      dialog.querySelector('[data-v2-menu-action="examples"]')?.addEventListener('click', () => {
        dialog.close()
        document.querySelector('[data-v2-action="examples"]')?.click()
      })
      dialog.querySelector('[data-v2-menu-action="tools"]').addEventListener('click', () => {
        dialog.close()
        showTools()
      })
    })
    document.querySelector('[data-v2-planning-routes]')?.addEventListener('click', () => {
      document.dispatchEvent(new CustomEvent('rutahoy:open-planning-routes'))
    })
    document.querySelector('[data-v2-follow-all]')?.addEventListener('click', () => {
      document.dispatchEvent(new CustomEvent('rutahoy:open-follow-routes'))
    })
    document.querySelector('[data-v2-planning-tools]')?.addEventListener('click', showTools)
    document.querySelector('[data-v2-action="theme-settings"]')?.addEventListener('click', () => document.querySelector('[data-v2-action="theme"]')?.click())
    document.querySelectorAll('[data-v2-autosubmit]').forEach(input => input.addEventListener('change', () => input.form.requestSubmit()))
    document.querySelector('[data-v2-action="depot"]')?.addEventListener('click', () => {
      const dialog = document.querySelector('#aux')
      dialog.showModal()
      const lat = dialog.querySelector('#depotLat')
      const lng = dialog.querySelector('#depotLng')
      const start = lat.value && lng.value ? [Number(lat.value), Number(lng.value)] : [-34.6037, -58.3816]
      if (window.L && !dialog._v2Map) {
        const map = window.L.map('depotMap').setView(start, lat.value ? 15 : 11)
        window.L.tileLayer(dialog.querySelector('#depotMap').dataset.tilesUrl, { maxZoom: 19, attribution: '&copy; OpenStreetMap contributors' }).addTo(map)
        let marker
        const setPoint = point => {
          lat.value = point.lat.toFixed(6)
          lng.value = point.lng.toFixed(6)
          marker?.remove()
          marker = window.L.marker([point.lat, point.lng], { draggable: true }).addTo(map)
          marker.on('dragend', () => setPoint(marker.getLatLng()))
        }
        map.on('click', event => setPoint(event.latlng))
        if (lat.value && lng.value) setPoint({ lat: Number(lat.value), lng: Number(lng.value) })
        dialog._v2Map = map
        dialog._v2SetPoint = setPoint
        for (const input of [lat, lng]) input.addEventListener('change', () => {
          if (!lat.value || !lng.value) return
          const point = { lat: Number(lat.value), lng: Number(lng.value) }
          if (!Number.isFinite(point.lat) || !Number.isFinite(point.lng)) return
          setPoint(point)
          map.setView([point.lat, point.lng], Math.max(map.getZoom(), 15))
        })
      }
      requestAnimationFrame(() => dialog._v2Map?.invalidateSize())
      dialog.querySelectorAll('[data-v2-aux-close]').forEach(button => button.addEventListener('click', () => dialog.close(), { once: true }))
      dialog.querySelector('[data-v2-use-center]')?.addEventListener('click', () => dialog._v2SetPoint?.(dialog._v2Map.getCenter()), { once: true })
      dialog.querySelector('[data-v2-remove-point]')?.addEventListener('click', () => { lat.value = ''; lng.value = ''; dialog._v2Map.eachLayer(layer => { if (layer instanceof window.L.Marker) layer.remove() }) }, { once: true })
      const search = dialog.querySelector('[data-v2-search-depot]')
      search?.addEventListener('click', async () => {
        const street = dialog.querySelector('#depotStreet').value.trim()
        const city = dialog.querySelector('#depotCity').value.trim()
        const matches = dialog.querySelector('#depotMatches')
        if (!street || !city) { matches.textContent = 'Ingresá calle y localidad para buscar.'; return }
        dialog._v2Search?.abort()
        const controller = new AbortController()
        dialog._v2Search = controller
        matches.textContent = 'Buscando con Photon…'
        const center = dialog._v2Map?.getCenter()
        const params = new URLSearchParams({ q: `${street}, ${city}`, limit: '5' })
        if (center) { params.set('lat', center.lat); params.set('lon', center.lng) }
        const country = document.querySelector('#country')?.value
        if (country) params.set('countrycode', country)
        try {
          const response = await fetch(`https://photon.komoot.io/api/?${params}`, { signal: controller.signal })
          if (!response.ok) throw new Error('Photon no respondió')
          const data = await response.json()
          if (controller.signal.aborted || !dialog.open) return
          matches.replaceChildren()
          const features = data.features.filter(feature => feature.geometry?.type === 'Point').slice(0, 5)
          if (!features.length) { matches.textContent = 'Sin resultados. Marcá el punto en el mapa.'; return }
          for (const feature of features) {
            const button = document.createElement('button')
            button.type = 'button'
            button.className = 'geoOpt'
            button.textContent = [...new Set([feature.properties.name, feature.properties.street, feature.properties.housenumber, feature.properties.city, feature.properties.district].filter(Boolean))].join(' · ')
            button.addEventListener('click', () => {
              const [longitude, latitude] = feature.geometry.coordinates
              dialog._v2SetPoint?.({ lat: latitude, lng: longitude })
              dialog._v2Map?.setView([latitude, longitude], 16)
              matches.replaceChildren()
            })
            matches.append(button)
          }
        } catch (error) {
          if (!controller.signal.aborted) matches.textContent = 'No se pudo consultar Photon. Marcá el punto manualmente.'
        }
      }, { once: true })
    })
    document.querySelectorAll('[data-v2-action="examples"]').forEach(control => control.addEventListener('click', () => {
      const dialog = document.querySelector('#modal')
      const token = document.querySelector('meta[name="csrf-token"]').content
      dialog.className = ''
      dialog.innerHTML = `<form id="examplesForm" method="post" action="/admin/ejemplos/demo"><input type="hidden" name="authenticity_token" value="${token}"><div class="modhead between"><h2 id="modtitle">Probar el recorrido</h2><button type="button" class="icon" data-v2-dialog-close aria-label="Cerrar" title="Cerrar"><svg class="ic" width="18" height="18" aria-hidden="true"><use href="#ic-X"></use></svg></button></div><div class="modbody"><div class="bad" data-error hidden role="alert"></div><p>Elegí dónde trabajar. Los avances de cada ejemplo se guardan por separado.</p><button type="submit" class="slot" data-v2-sample="empty"><span class="pic"><svg class="ic" width="19" height="19" aria-hidden="true"><use href="#ic-CircleDashed"></use></svg></span><span class="rowtext"><b>Empezar de cero</b><small>Continuar con tus altas y tus rutas.</small></span></button><button type="submit" class="slot" data-v2-sample="demo"><span class="pic"><svg class="ic" width="19" height="19" aria-hidden="true"><use href="#ic-Truck"></use></svg></span><span class="rowtext"><b>Distribuidora de ejemplo</b><small>7 conductores, 5 vehículos y 17 clientes de zona sur.</small></span></button></div><div class="modfoot"><button type="button" class="ghost" data-v2-dialog-close>Volver</button></div></form>`
      dialog.showModal()
      dialog.querySelectorAll('[data-v2-dialog-close]').forEach(button => button.addEventListener('click', () => dialog.close()))
      dialog.querySelectorAll('[data-v2-sample]').forEach(button => button.addEventListener('click', () => {
        dialog.querySelector('form').action = `/admin/ejemplos/${button.dataset.v2Sample}`
      }))
    }))
    const automaticDialog = document.querySelector('#modal[data-v2-auto-open]')
    if (automaticDialog && !automaticDialog.open) {
      automaticDialog.showModal()
      automaticDialog.querySelector('[autofocus]')?.focus({ preventScroll: true })
      const returnPath = automaticDialog.dataset.v2ReturnPath
      automaticDialog.querySelectorAll('[data-v2-dialog-close]').forEach(control => control.addEventListener('click', () => location.assign(returnPath)))
      automaticDialog.addEventListener('close', () => location.assign(returnPath), { once: true })
      const driverForm = automaticDialog.querySelector('#driverForm')
      const orderForm = automaticDialog.querySelector('#orderForm')
      if (orderForm) {
        const body = orderForm.querySelector('.modbody')
        body.tabIndex = -1
        body.focus({ preventScroll: true })
      }
      if (driverForm) {
        const driverBody = driverForm.querySelector('.modbody')
        driverBody.tabIndex = -1
        driverForm.querySelector('.modhead button').focus({ preventScroll: true })
        const driverTab = selected => {
          driverForm.querySelector('#generalD').hidden = selected !== 'general'
          driverForm.querySelector('#scheduleD').hidden = selected !== 'schedule'
          driverForm.querySelectorAll('[data-v2-driver-tab]').forEach(control => control.setAttribute('aria-pressed', String(control.dataset.v2DriverTab === selected)))
          automaticDialog.querySelector('.modbody').scrollTop = 0
        }
        driverForm.querySelectorAll('[data-v2-driver-tab]').forEach(control => control.addEventListener('click', () => driverTab(control.dataset.v2DriverTab)))
        driverForm.querySelectorAll('[data-v2-work-day]').forEach(control => control.addEventListener('change', () => {
          const day = control.dataset.v2WorkDay
          driverForm.querySelector(`#work${day}`).hidden = !control.checked
          driverForm.querySelector(`#free${day}`).hidden = control.checked
        }))
        driverForm.querySelector('[data-v2-copy-week]')?.addEventListener('click', () => {
          if (!driverForm.querySelector('#w1').checked) {
            driverTab('schedule')
            const alert = driverForm.querySelector('[data-error]')
            alert.textContent = 'Activá el lunes antes de copiar el horario.'
            alert.hidden = false
            return
          }
          for (const day of [2, 3, 4, 5]) {
            const checkbox = driverForm.querySelector(`#w${day}`)
            checkbox.checked = true
            checkbox.dispatchEvent(new Event('change'))
            driverForm.querySelector(`#in${day}`).value = driverForm.querySelector('#in1').value
            driverForm.querySelector(`#out${day}`).value = driverForm.querySelector('#out1').value
          }
        })
        driverForm.addEventListener('submit', event => {
          if (!driverForm.querySelector('#dName').value.trim()) {
            event.preventDefault()
            driverTab('general')
            driverForm.querySelector('#dName').reportValidity()
          }
        })
      }
    }
    const search = document.querySelector('[data-v2-search]')
    const filter = document.querySelector('[data-v2-filter]')
    if (search && filter && !search.dataset.bound) {
      search.dataset.bound = "true"
      const fold = value => value.toLocaleLowerCase("es-AR").normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim()
      const update = () => {
        const query = fold(search.value)
        let count = 0
        document.querySelectorAll('[data-v2-row]').forEach(row => {
          row.hidden = !(fold(row.dataset.search).includes(query) && (filter.value === "all" || filter.value === row.dataset.status))
          if (!row.hidden) count += 1
        })
        const counter = document.querySelector('#totalShown')
        if (counter) counter.textContent = `${count} ${count === 1 ? counter.dataset.v2Label : counter.dataset.v2Plural}`
      }
      search.addEventListener("input", update)
      filter.addEventListener("change", update)
    }
    if (search && !filter && !search.dataset.bound) {
      search.dataset.bound = "true"
      const rows = [...document.querySelectorAll('[data-v2-row]')]
      const empty = document.querySelector('#dirEmpty')
      const counter = document.querySelector('#totalShown')
      const fold = value => value.toLocaleLowerCase('es-AR').normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim()
      search.addEventListener('input', () => {
        const query = fold(search.value)
        let count = 0
        rows.forEach(row => { row.hidden = !fold(row.dataset.search).includes(query); if (!row.hidden) count += 1 })
        if (counter) counter.textContent = `${count} ${count === 1 ? counter.dataset.v2Label : counter.dataset.v2Plural}`
        if (empty && rows.length) empty.hidden = count > 0
      })
    }
  }
  document.addEventListener("DOMContentLoaded", init)
  document.addEventListener("turbo:load", init)
})()
