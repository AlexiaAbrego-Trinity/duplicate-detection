import { LightningElement, api, wire } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import getCaseDuplicateAlert from "@salesforce/apex/TRM_DuplicateDetectionApi.getCaseDuplicateAlert";
import getCaseReferencedLineItems from "@salesforce/apex/TRM_DuplicateDetectionApi.getCaseReferencedLineItems";
import getReferencingLineItems from "@salesforce/apex/TRM_DuplicateDetectionApi.getReferencingLineItems";

export default class TrmCaseDuplicateAlert extends NavigationMixin(
  LightningElement,
) {
  @api recordId;

  alertData;
  error;
  isLoading = true;

  // Modal state
  showModal = false;
  showDetailsModal = false;
  referencedLineItems = [];
  referencingLineItems = [];
  selectedLineItem = null;
  isLoadingModal = false;
  modalError = null;

  @wire(getCaseDuplicateAlert, { caseId: "$recordId" })
  wiredAlertData({ error, data }) {
    this.isLoading = false;
    if (data) {
      this.alertData = data;
      this.error = undefined;
    } else if (error) {
      this.error = error;
      this.alertData = undefined;
      console.error("Error loading case duplicate alert:", error);
    }
  }

  get hasData() {
    return this.alertData && this.alertData.hasData === true;
  }

  get isReferencedBy() {
    return this.alertData && this.alertData.alertType === "referencedBy";
  }

  get level1ModalClass() {
    return this.showDetailsModal
      ? "slds-modal slds-fade-in-open modal-level1-dimmed"
      : "slds-modal slds-fade-in-open";
  }

  get alertClass() {
    // Always info (blue) for referenced by alerts
    return "alert-container alert-info";
  }

  get iconName() {
    return "utility:info";
  }

  get iconVariant() {
    return "info";
  }

  get alertTitle() {
    return "Referenced as Duplicate";
  }

  get alertMessage() {
    return "At least one line item in this case has been detected as a potential duplicate.";
  }

  // Modal handlers
  async handleSeeDetails() {
    this.showModal = true;
    this.isLoadingModal = true;
    this.modalError = null;

    try {
      const result = await getCaseReferencedLineItems({
        caseId: this.recordId,
      });
      this.referencedLineItems = result.map((item) => ({
        ...item,
        formattedCharge: this.formatCurrency(item.charge),
        formattedStartDate: this.formatDate(item.serviceStartDate),
        formattedEndDate: this.formatDate(item.serviceEndDate),
      }));
    } catch (error) {
      console.error("Error loading referenced line items:", error);
      this.modalError = error.body?.message || "Error loading line items";
    } finally {
      this.isLoadingModal = false;
    }
  }

  handleCloseModal() {
    this.showModal = false;
    this.referencedLineItems = [];
    this.modalError = null;
  }

  async handleViewReferences(event) {
    const lineItemId = event.currentTarget.dataset.id;
    const lineItem = this.referencedLineItems.find(
      (item) => item.id === lineItemId,
    );

    this.selectedLineItem = lineItem;
    this.showDetailsModal = true;
    this.isLoadingModal = true;
    this.modalError = null;

    try {
      const result = await getReferencingLineItems({ lineItemId: lineItemId });
      this.referencingLineItems = result.map((item) => ({
        ...item,
        formattedCharge: this.formatCurrency(item.charge),
        formattedStartDate: this.formatDate(item.serviceStartDate),
        formattedEndDate: this.formatDate(item.serviceEndDate),
      }));
    } catch (error) {
      console.error("Error loading referencing line items:", error);
      this.modalError =
        error.body?.message || "Error loading referencing line items";
    } finally {
      this.isLoadingModal = false;
    }
  }

  handleCloseDetailsModal() {
    this.showDetailsModal = false;
    this.referencingLineItems = [];
    this.selectedLineItem = null;
    this.modalError = null;
  }

  handleNavigateToCase(event) {
    const caseId = event.currentTarget.dataset.caseId;
    if (!caseId || caseId === "null") {
      console.warn(
        "trmCaseDuplicateAlert: No valid Case ID available for navigation. Bill_Case_Data__c may not be populated on the referencing record.",
      );
      return;
    }
    this[NavigationMixin.Navigate]({
      type: "standard__recordPage",
      attributes: {
        recordId: caseId,
        objectApiName: "Case",
        actionName: "view",
      },
    });
  }

  // Utility methods
  formatCurrency(value) {
    if (value == null) return "$0.00";
    return new Intl.NumberFormat("en-US", {
      style: "currency",
      currency: "USD",
    }).format(value);
  }

  formatDate(value) {
    if (!value) return "";
    return new Date(value).toLocaleDateString("en-US");
  }
}
