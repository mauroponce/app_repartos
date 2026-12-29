import { Controller } from "@hotwired/stimulus"
import { DirectUpload } from "@rails/activestorage"

const RECEIPT_MAX_BYTES = 10 * 1024 * 1024
const RECEIPT_TYPES = ["image/jpeg", "image/png", "image/webp", "application/pdf"]

export default class extends Controller {
  static targets = [
    "paymentDialog",
    "paymentForm",
    "amount",
    "method",
    "preview",
    "previewLabel",
    "previewAmount",
    "receipt",
    "receiptStatus",
    "receiptBlobId",
    "submitButton"
  ]

  static values = {
    balance: Number,
    openingKnown: Boolean,
    directUploadUrl: String,
    autoOpen: Boolean
  }

  connect() {
    if (this.autoOpenValue) this.openPayment()
  }

  openPayment() {
    this.paymentFormTarget.reset()
    this.receiptStatusTarget.textContent = ""
    this.updatePreview()
    this.paymentDialogTarget.showModal()
    this.amountTarget.focus()
  }

  closePayment() {
    if (this.uploading) {
      this.receiptStatusTarget.textContent = "Esperá a que termine la carga del comprobante."
      return
    }
    this.paymentDialogTarget.close()
  }

  preventCloseDuringUpload(event) {
    if (!this.uploading) return
    event.preventDefault()
    this.receiptStatusTarget.textContent = "Esperá a que termine la carga del comprobante."
  }

  closeOnBackdrop(event) {
    if (event.target === event.currentTarget) this.closePayment()
  }

  receiptSelected() {
    this.receiptBlobIdTarget.value = ""
    const file = this.receiptTarget.files[0]
    if (!file) {
      this.receiptStatusTarget.textContent = ""
      return
    }
    if (!this.validReceipt(file)) {
      this.receiptStatusTarget.textContent = "Elegí una imagen JPEG, PNG, WebP o un PDF de hasta 10 MB."
      return
    }
    this.receiptStatusTarget.textContent = "Se subirá directamente a R2 al registrar el pago."
  }

  async submitPayment(event) {
    const file = this.receiptTarget.files[0]
    if (!file || this.receiptBlobIdTarget.value) return

    event.preventDefault()
    if (this.uploading) return
    if (!this.validReceipt(file)) {
      this.receiptStatusTarget.textContent = "Elegí una imagen JPEG, PNG, WebP o un PDF de hasta 10 MB."
      return
    }

    this.uploading = true
    this.submitButtonTarget.disabled = true
    this.receiptStatusTarget.textContent = "Subiendo comprobante directamente a R2…"
    try {
      const blob = await this.uploadReceipt(file)
      this.receiptBlobIdTarget.value = blob.signed_id
      this.receiptStatusTarget.textContent = "Comprobante cargado. Registrando el pago…"
      this.paymentFormTarget.requestSubmit()
    } catch (error) {
      this.receiptStatusTarget.textContent = `No se pudo subir el comprobante: ${error.message}`
    } finally {
      this.uploading = false
      this.submitButtonTarget.disabled = false
    }
  }

  validReceipt(file) {
    return RECEIPT_TYPES.includes(file.type) && file.size > 0 && file.size <= RECEIPT_MAX_BYTES
  }

  uploadReceipt(file) {
    return new Promise((resolve, reject) => {
      new DirectUpload(file, this.directUploadUrlValue).create((error, blob) => {
        if (error) {
          reject(new Error(error))
        } else {
          resolve(blob)
        }
      })
    })
  }

  updatePreview() {
    const amount = Number.parseFloat(this.amountTarget.value)
    const method = this.methodTargets.find((radio) => radio.checked)?.value

    this.previewLabelTarget.textContent = method === "transfer" ? "Saldo actual · si se confirma" : "Saldo después del pago"

    if (!Number.isFinite(amount) || amount <= 0) {
      this.previewTarget.classList.remove("is-good")
      this.previewAmountTarget.textContent = "Ingresá el importe"
      return
    }

    if (!this.openingKnownValue) {
      this.previewTarget.classList.remove("is-good")
      this.previewAmountTarget.textContent = "Saldo previo por confirmar"
      return
    }

    const projectedBalance = this.balanceValue - amount
    this.previewTarget.classList.toggle("is-good", projectedBalance <= 0)
    if (method === "transfer") {
      this.previewAmountTarget.textContent = `${this.balanceStatus(this.balanceValue)} → ${this.balanceStatus(projectedBalance)}`
    } else {
      this.previewAmountTarget.textContent = this.balanceStatus(projectedBalance)
    }
  }

  balanceStatus(balance) {
    const formatted = new Intl.NumberFormat("es-AR", {
      style: "currency",
      currency: "ARS",
      maximumFractionDigits: 2,
      minimumFractionDigits: 0
    }).format(Math.abs(balance))

    if (balance > 0) return `${formatted} pendientes`
    if (balance < 0) return `${formatted} a favor`
    return "Al día"
  }

}
