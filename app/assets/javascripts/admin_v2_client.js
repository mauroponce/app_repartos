(() => {
  const init = () => {
    const form = document.querySelector('#clientForm')
    const dialog = form?.closest('dialog')
    if (!form || !dialog || form.dataset.v2Ready) return
    form.dataset.v2Ready = 'true'
    const input = selector => form.querySelector(selector)
    const changed = input('#weeklyChanged')
    const markChanged = () => { changed.value = '1' }
    const showError = message => {
      const box = input('[data-error]')
      box.textContent = message
      box.hidden = false
      box.scrollIntoView({ block: 'nearest' })
    }
    const selectedDays = () => [...form.querySelectorAll('[id^="daySelected"]')].filter(row => row.value === '1')
    const refresh = () => {
      const visiting = input('#kindC').value === 'visit'
      input('#daysBlock').hidden = !visiting
      input('#orderHelp').hidden = visiting
      input('[data-v2-client-no-days]').hidden = selectedDays().length > 0
      form.querySelectorAll('[data-v2-client-rule]').forEach(rule => {
        const day = rule.dataset.v2ClientRule
        const active = input(`#daySelected${day}`).value === '1'
        rule.hidden = !active
        const mode = rule.querySelector('.hourMode').value
        rule.querySelectorAll('[data-v2-client-time]').forEach(holder => {
          const visible = holder.dataset.v2ClientTime === mode
          holder.hidden = !visible
          holder.querySelectorAll('input').forEach(field => { field.required = visiting && active && visible })
        })
      })
    }
    input('#kindC').addEventListener('change', () => { markChanged(); refresh() })
    form.querySelectorAll('[data-v2-client-day]').forEach(button => button.addEventListener('click', () => {
      const day = button.dataset.v2ClientDay
      const active = button.getAttribute('aria-pressed') !== 'true'
      button.setAttribute('aria-pressed', String(active))
      input(`#daySelected${day}`).value = active ? '1' : '0'
      markChanged()
      refresh()
    }))
    form.querySelectorAll('[data-v2-client-rule]').forEach(rule => {
      rule.querySelector('.hourMode').addEventListener('change', () => { markChanged(); refresh() })
      rule.querySelectorAll('input').forEach(field => field.addEventListener('change', markChanged))
    })
    refresh()

    const lat = input('#customerLat'), lng = input('#customerLng'), confirmed = input('#locationConfirmed')
    const latitude = input('#latitude'), longitude = input('#longitude')
    const label = input('#locLabel'), remove = input('[data-v2-client-unset]')
    const target = input('#mini')
    const initial = lat.value && lng.value ? [Number(lat.value), Number(lng.value)] : null
    const depot = target.dataset.depotLat && target.dataset.depotLng ?
      [Number(target.dataset.depotLat), Number(target.dataset.depotLng)] : [-34.7583, -58.4148]
    let map, marker, searchController
    const setPoint = (point, focus = false) => {
      if (point && (!Number.isFinite(point[0]) || !Number.isFinite(point[1]) || Math.abs(point[0]) > 85 || Math.abs(point[1]) > 180)) {
        showError('Completá coordenadas válidas.')
        return
      }
      const value = point?.map(number => Number(number.toFixed(6))) || null
      lat.value = value?.[0] ?? ''
      lng.value = value?.[1] ?? ''
      latitude.value = lat.value
      longitude.value = lng.value
      confirmed.value = value ? 'true' : 'false'
      label.textContent = value ? 'Punto elegido · Podés moverlo' : 'Marcá un punto o guardá sin ubicar.'
      remove.hidden = !value
      marker?.remove()
      marker = null
      if (value && map) {
        marker = window.L.marker(value, { draggable: true, title: 'Punto elegido' }).addTo(map)
        marker.on('dragend', () => { const p = marker.getLatLng(); setPoint([p.lat, p.lng]) })
        if (focus) map.setView(value, 16)
      }
    }
    const bootMap = () => {
      if (!dialog.open || map) return
      if (!window.L) { setTimeout(bootMap, 100); return }
      try {
        map = window.L.map(target, { preferCanvas: true, zoomControl: false, minZoom: 4, maxZoom: 19 }).setView(initial || depot, initial ? 16 : 13)
        map.attributionControl.setPrefix(false)
        window.L.control.zoom({ position: 'bottomleft', zoomInTitle: 'Acercar', zoomOutTitle: 'Alejar' }).addTo(map)
        window.L.tileLayer(target.dataset.tilesUrl, { maxZoom: 19, attribution: '© <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a>' }).addTo(map)
        map.on('click', event => setPoint([event.latlng.lat, event.latlng.lng]))
        if (initial) setPoint(initial)
        else setPoint(null)
        requestAnimationFrame(() => map.invalidateSize())
      } catch (_) {
        const error = input('#miniErr')
        error.textContent = 'Mapa no disponible. Podés ingresar coordenadas.'
        error.hidden = false
      }
    }
    if (dialog.open) bootMap()
    else dialog.addEventListener('toggle', bootMap, { once: true })
    for (const field of [input('#street'), input('#city')]) field.addEventListener('input', () => {
      searchController?.abort()
      input('#geoMatches').replaceChildren()
      setPoint(null)
    })
    remove.addEventListener('click', () => setPoint(null))
    input('[data-v2-client-center]').addEventListener('click', () => {
      if (!map) return showError('El mapa no está disponible. Ingresá las coordenadas.')
      const center = map.getCenter()
      setPoint([center.lat, center.lng])
    })
    input('[data-v2-client-coords]').addEventListener('click', () => {
      const coords = input('#geoCoords')
      coords.hidden = !coords.hidden
      if (!coords.hidden) latitude.focus()
    })
    input('[data-v2-client-apply]').addEventListener('click', () => {
      if (!latitude.value || !longitude.value) return showError('Completá latitud y longitud.')
      setPoint([Number(latitude.value), Number(longitude.value)], true)
    })
    input('[data-v2-client-geo-search]').addEventListener('click', async () => {
      const street = input('#street').value.trim(), city = input('#city').value.trim()
      if (!street || !city) return showError('Ingresá calle y localidad para buscar.')
      searchController?.abort()
      searchController = new AbortController()
      const signal = searchController.signal
      const holder = input('#geoMatches')
      holder.textContent = 'Buscando con Photon…'
      const params = new URLSearchParams({ q: `${street}, ${city}`, limit: '5' })
      const center = map?.getCenter()
      if (center) { params.set('lat', center.lat); params.set('lon', center.lng) }
      try {
        const response = await fetch(`https://photon.komoot.io/api/?${params}`, { signal })
        if (!response.ok) throw new Error('Photon no respondió')
        const json = await response.json()
        if (signal.aborted || !dialog.open) return
        holder.replaceChildren()
        const matches = json.features.filter(feature => feature.geometry?.type === 'Point').slice(0, 5)
        if (!matches.length) { holder.textContent = 'Sin resultados. Marcá el punto en el mapa.'; return }
        matches.forEach(feature => {
          const button = document.createElement('button')
          button.type = 'button'
          button.className = 'geoOpt'
          button.textContent = [...new Set([feature.properties.name, feature.properties.street, feature.properties.housenumber,
            feature.properties.city, feature.properties.district].filter(Boolean))].join(' · ')
          button.addEventListener('click', () => {
            const [x, y] = feature.geometry.coordinates
            setPoint([y, x], true)
            holder.replaceChildren()
          })
          holder.append(button)
        })
      } catch (_) {
        if (!signal.aborted) holder.textContent = 'No se pudo consultar Photon. Marcá el punto manualmente.'
      }
    })
    form.addEventListener('submit', event => {
      if (input('#kindC').value === 'visit' && !selectedDays().length) {
        event.preventDefault()
        showError('Elegí al menos un día de visita.')
      }
    })
  }
  const initOrder = () => {
    const form = document.querySelector('#orderForm')
    if (!form || form.dataset.v2Ready) return
    form.dataset.v2Ready = 'true'
    const input = selector => form.querySelector(selector)
    const dialog = form.closest('dialog')
    const selected = input('#cid'), combo = input('#combo'), query = input('#clientInput')
    const pop = input('#pop'), options = input('#options'), count = input('#resultCount')
    const initialDay = JSON.parse(form.dataset.v2OrderDay)
    const products = JSON.parse(form.dataset.v2Products)
    const fold = value => String(value || '').toLocaleLowerCase('es-AR').normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim()
    let lastSelected = { id: selected.value, name: query.value, address: input('#qaddr').textContent,
      located: input('#qwarn').hidden }
    let matches = [], activeIndex = -1, searchToken = 0, dayToken = 0, removedItems = new Set(), currentDay = initialDay
    const error = message => {
      const box = input('[data-error]')
      box.textContent = message
      box.hidden = false
      box.scrollIntoView({ block: 'nearest' })
    }
    const clearError = () => { input('[data-error]').hidden = true }
    if (form.dataset.v2Plan === 'true') {
      const markDirty = () => { form.dataset.v2Dirty = 'true' }
      form.addEventListener('input', markDirty)
      form.addEventListener('change', markDirty)
    }
    const setOpen = value => { pop.hidden = !value; query.setAttribute('aria-expanded', String(value)) }
    const row = item => {
      const holder = document.createElement('div')
      holder.className = 'goodRow'
      holder.innerHTML = `<div class="between"><label class="field">Producto (opcional)<input class="gname" list="stock" placeholder="Ej. Agua mineral" maxlength="80"></label><button type="button" class="icon" data-v2-order-remove-item aria-label="Quitar producto" title="Quitar producto"><svg class="ic" width="18" height="18" aria-hidden="true"><use href="#ic-Trash2"></use></svg></button></div><div class="pair"><label class="field">Cantidad<input type="number" inputmode="decimal" min=".001" max="99999" step=".001" class="gqty"></label><label class="field">Unidad<select class="gunit"><option value="box">Caja</option><option value="bag">Bolsa</option><option value="unit">Unidad</option><option value="l">Litro</option><option value="kg">Kg</option><option value="pack">Paquete</option></select></label></div>`
      holder.querySelector('.gname').value = item.description || ''
      holder.querySelector('.gname').dataset.itemId = item.id || ''
      holder.querySelector('.gqty').value = item.quantity || 1
      holder.querySelector('.gunit').value = item.unit || 'box'
      input('#goodList').append(holder)
      return holder
    }
    const showDay = day => {
      currentDay = day
      removedItems = new Set()
      for (const [key, field] of [['order_id', '#existingOrder'], ['schedule_id', '#existingSchedule'],
        ['revision', '#existingRevision'], ['items_revision', '#existingItemsRevision']]) input(field).value = day[key] || ''
      const state = day.state
      const blocked = ['assigned', 'multiple', 'cancelled'].includes(state)
      input('#orderFields').hidden = blocked
      input('.modfoot button[type="submit"]').disabled = blocked
      input('#obligation').textContent = state === 'scheduled' || state === 'existing' ?
        'Ya figura en este día. Esta carga actualiza solo la parada de esta fecha.' :
        blocked ? 'Esta fecha ya tiene una parada asignada o cancelada. Revisala en Planificar rutas.' : ''
      input('#workKind').value = day.operation_kind || 'delivery'
      input('#nPacks').value = day.package_count ?? ''
      input('#goodList').replaceChildren()
      ;(day.items || []).forEach(row)
      input('#typeO').value = day.time_preference || 'none'
      input('#prefO').value = day.preferred_time || '10:30'
      input('#startO').value = day.window_start || '09:00'
      input('#endO').value = day.window_end || '12:00'
      input('#oNotes').value = day.notes || ''
      refreshFields()
    }
    const refreshFields = () => {
      const delivery = input('#workKind').value === 'delivery'
      input('#goods').hidden = !delivery
      input('#nPacks').required = delivery && input('#nPacks').dataset.capacityRequired === 'true'
      input('#goods').querySelectorAll('input, select').forEach(field => { field.disabled = !delivery })
      const mode = input('#typeO').value
      form.querySelectorAll('[data-v2-order-time]').forEach(holder => {
        holder.hidden = holder.dataset.v2OrderTime !== mode
        holder.querySelectorAll('input').forEach(field => { field.required = !holder.hidden })
      })
    }
    const renderOptions = () => {
      options.replaceChildren()
      matches.forEach((customer, index) => {
        const button = document.createElement('button')
        button.type = 'button'
        button.id = `clientOption${index}`
        button.role = 'option'
        button.className = 'option'
        button.setAttribute('aria-selected', String(index === activeIndex))
        const title = document.createElement('strong')
        title.textContent = customer.name
        const address = document.createElement('small')
        address.textContent = [customer.address, customer.city].filter(Boolean).join(', ')
        button.append(title, address)
        button.addEventListener('click', () => choose(customer))
        options.append(button)
      })
      count.textContent = `${matches.length} ${matches.length === 1 ? 'cliente' : 'clientes'}`
      if (!matches.length) options.textContent = 'Sin coincidencias'
      query.setAttribute('aria-activedescendant', activeIndex >= 0 ? `clientOption${activeIndex}` : '')
    }
    const search = async () => {
      const token = ++searchToken
      const term = query.value.trim()
      setOpen(true)
      options.textContent = 'Buscando clientes…'
      let page = 1, rows = []
      try {
        while (page) {
          const url = new URL(form.dataset.v2CustomerUrl, location.origin)
          url.searchParams.set('picker', '1')
          url.searchParams.set('q', term)
          url.searchParams.set('page', String(page))
          const response = await fetch(url, { headers: { Accept: 'application/json' } })
          if (!response.ok) throw new Error('No se pudo buscar')
          const result = await response.json()
          if (token !== searchToken || !dialog.open) return
          rows.push(...result.customers)
          page = result.next_page
        }
        matches = rows.sort((a, b) => a.name.localeCompare(b.name, 'es-AR', { sensitivity: 'base' }) ||
          a.address.localeCompare(b.address, 'es-AR', { sensitivity: 'base' }))
        activeIndex = -1
        renderOptions()
      } catch (_) {
        if (token === searchToken) options.textContent = 'No se pudo buscar. Volvé a intentar.'
      }
    }
    const choose = customer => {
      selected.value = customer.id
      query.value = customer.name
      query.readOnly = true
      input('#qaddr').textContent = [customer.address, customer.city].filter(Boolean).join(', ')
      input('#qaddr').hidden = false
      input('#qwarn').hidden = customer.located
      combo.classList.add('selected')
      lastSelected = { id: customer.id, name: customer.name, address: input('#qaddr').textContent,
        located: customer.located }
      setOpen(false)
      clearError()
      loadDay()
    }
    form.addEventListener('v2:order-open', event => {
      if (event.detail?.customer) choose(event.detail.customer)
      else if (!selected.value) { query.focus(); search() }
    })
    const loadDay = async () => {
      if (!selected.value) return
      const token = ++dayToken
      const url = new URL(form.dataset.v2DayUrl, location.origin)
      url.searchParams.set('customer_id', selected.value)
      url.searchParams.set('date', input('#oDate').value)
      input('#obligation').textContent = 'Revisando la fecha…'
      input('#orderFields').inert = true
      input('.modfoot button[type="submit"]').disabled = true
      try {
        const response = await fetch(url, { headers: { Accept: 'application/json' } })
        if (!response.ok) throw new Error('No se pudo revisar la fecha')
        const day = await response.json()
        if (token === dayToken) {
          showDay(day)
          input('#orderFields').inert = false
        }
      } catch (_) {
        if (token === dayToken) error('No se pudo revisar la fecha. Volvé a intentar.')
      }
    }
    input('[data-v2-order-clear]').addEventListener('click', () => {
      selected.value = ''
      query.readOnly = false
      query.value = ''
      input('#qaddr').textContent = ''
      input('#qaddr').hidden = true
      input('#qwarn').hidden = true
      combo.classList.remove('selected')
      input('#obligation').textContent = ''
      query.focus()
      search()
    })
    input('[data-v2-order-open]').addEventListener('click', () => {
      if (query.readOnly) query.readOnly = false
      query.focus()
      search()
    })
    query.addEventListener('focus', () => { if (!query.readOnly) search() })
    query.addEventListener('input', () => {
      selected.value = ''
      combo.classList.remove('selected')
      search()
    })
    query.addEventListener('keydown', event => {
      if (event.key === 'Escape') {
        if (pop.hidden) return
        event.preventDefault()
        setOpen(false)
        if (lastSelected.id) choose(lastSelected)
        return
      }
      if (event.key === 'Tab') { setOpen(false); return }
      if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) {
        event.preventDefault()
        if (pop.hidden) { search(); return }
        if (!matches.length) return
        activeIndex = event.key === 'Home' ? 0 : event.key === 'End' ? matches.length - 1 :
          event.key === 'ArrowDown' ? (activeIndex + 1) % matches.length : (activeIndex + matches.length - 1) % matches.length
        renderOptions()
        options.querySelector(`#clientOption${activeIndex}`)?.scrollIntoView({ block: 'nearest' })
      }
      if (event.key === 'Enter' && !pop.hidden) {
        event.preventDefault()
        if (activeIndex >= 0) choose(matches[activeIndex])
      }
    })
    input('#oDate').addEventListener('change', () => {
      const date = new Date(`${input('#oDate').value}T12:00:00Z`)
      if (Number.isFinite(date.valueOf())) {
        const weekdays = ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb']
        const months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic']
        input('.modfoot button[type="submit"]').textContent = `Guardar para el ${weekdays[date.getUTCDay()]} ${date.getUTCDate()} ${months[date.getUTCMonth()]}`
      }
      loadDay()
    })
    input('#workKind').addEventListener('change', refreshFields)
    input('#typeO').addEventListener('change', refreshFields)
    input('[data-v2-order-add-item]').addEventListener('click', () => row({}))
    input('#goodList').addEventListener('click', event => {
      const button = event.target.closest('[data-v2-order-remove-item]')
      if (!button) return
      const holder = button.closest('.goodRow')
      const id = holder.querySelector('.gname').dataset.itemId
      if (id) removedItems.add(id)
      holder.remove()
    })
    showDay(initialDay)
    form.addEventListener('v2:order-reset', () => { showDay(currentDay); form.dataset.v2Dirty = 'false'; clearError() })
    form.addEventListener('submit', async event => {
      event.preventDefault()
      clearError()
      if (!selected.value) return error('Elegí un cliente.')
      const kind = input('#workKind').value
      const packs = input('#nPacks').value
      let items = [...form.querySelectorAll('#goodList .goodRow')].map(holder => {
        const name = holder.querySelector('.gname').value.trim()
        const product = products.find(row => fold(row.name) === fold(name))
        return { id: holder.querySelector('.gname').dataset.itemId || null, product_id: product?.id || null,
          description: name, quantity: holder.querySelector('.gqty').value, unit: holder.querySelector('.gunit').value }
      })
      if (kind === 'delivery') {
        if (!items.length && packs) items = [{ description: 'Mercadería', quantity: packs, unit: 'pack' }]
        if (!items.length || items.some(row => !row.description || !(Number(row.quantity) > 0)))
          return error('Completá el producto y la cantidad de cada entrega.')
      }
      if (kind === 'visit' && currentDay.items?.length && !window.confirm('¿Quitar la mercadería solo de esta fecha y guardar una visita sin entrega?')) return
      if (input('#typeO').value === 'window' && input('#startO').value >= input('#endO').value)
        return error('El horario de inicio tiene que ser anterior al de cierre.')
      const values = {
        customer_id: selected.value, source: 'customers', scheduled_date: input('#oDate').value,
        operation_kind: kind, package_count: kind === 'visit' ? 0 : packs,
        existing_order_id: input('#existingOrder').value, existing_schedule_id: input('#existingSchedule').value,
        existing_revision: input('#existingRevision').value, existing_items_revision: input('#existingItemsRevision').value,
        clear_merchandise_confirmed: kind === 'visit' ? '1' : '0',
        time_preference: input('#typeO').value, preferred_time: input('#typeO').value === 'preferred' ? input('#prefO').value : '',
        window_start: input('#typeO').value === 'window' ? input('#startO').value : '',
        window_end: input('#typeO').value === 'window' ? input('#endO').value : '',
        notes: input('#oNotes').value, items, removed_item_ids: [...removedItems]
      }
      const submit = input('.modfoot button[type="submit"]')
      submit.disabled = true
      try {
        const response = await fetch(form.action, { method: 'POST', credentials: 'same-origin',
          headers: { 'Content-Type': 'application/json', Accept: 'application/json',
            'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]').content },
          body: JSON.stringify({ operation_id: form.dataset.operationId ||= crypto.randomUUID(), quick_stop: values }) })
        const result = await response.json()
        if (!response.ok) throw new Error(result.error || 'No se pudo guardar el pedido.')
        if (form.dataset.v2Plan === 'true') {
          form.dataset.v2Dirty = 'false'
          dialog.close()
          form.dataset.operationId = crypto.randomUUID()
          document.querySelector('[data-controller~="daily-planning"]')?.dispatchEvent(new CustomEvent('quick-stop:created', { detail: result }))
          loadDay()
        } else {
          location.assign('/admin/clientes?pedido_guardado=1')
        }
      } catch (cause) {
        error(cause.message)
      } finally { submit.disabled = false }
    })
  }
  document.addEventListener('DOMContentLoaded', () => { init(); initOrder() })
  document.addEventListener('turbo:load', () => { init(); initOrder() })
})()
