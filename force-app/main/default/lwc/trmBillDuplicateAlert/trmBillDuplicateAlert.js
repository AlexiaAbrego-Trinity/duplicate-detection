import { LightningElement, api, wire } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import getBillDuplicateAlert from "@salesforce/apex/TRM_DuplicateDetectionApi.getBillDuplicateAlert";

export default class TrmBillDuplicateAlert extends NavigationMixin(
  LightningElement,
) {
  @api recordId;

  alertData;
  error;
  isLoading = true;
  showLineItems = false;

  @wire(getBillDuplicateAlert, { billId: "$recordId" })
  wiredAlertData({ error, data }) {
    this.isLoading = false;
    if (data) {
      this.alertData = data;
      this.error = undefined;
    } else if (error) {
      this.error = error;
      this.alertData = undefined;
      console.error("Error loading bill duplicate alert:", error);
    }
  }

  get hasData() {
    return this.alertData && this.alertData.hasData === true;
  }

  get isReferencedBy() {
    return this.alertData && this.alertData.alertType === "referencedBy";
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
    return "At least one line item in this bill has been detected as a potential duplicate.";
  }

  get referencedByCountLabel() {
    const count = this.alertData.referencedByCount || 0;
    return `${count} Line Item${count > 1 ? "s" : ""}`;
  }

  get referencingCasesCountLabel() {
    const count = this.alertData.referencingCasesCount || 0;
    return `${count} Newer Case${count > 1 ? "s" : ""}`;
  }

  get lineItemsCountLabel() {
    const count = this.alertData.affectedLineItemsCount || 0;
    return `${count} Affected`;
  }

  get hasLineItems() {
    return (
      this.alertData &&
      this.alertData.affectedLineItems &&
      this.alertData.affectedLineItems.length > 0
    );
  }

  get affectedLineItems() {
    return this.alertData ? this.alertData.affectedLineItems : [];
  }

  get toggleButtonLabel() {
    return this.showLineItems ? "Hide Line Items" : "Show Line Items";
  }

  get toggleButtonIcon() {
    return this.showLineItems ? "utility:chevronup" : "utility:chevrondown";
  }

  handleToggleLineItems() {
    this.showLineItems = !this.showLineItems;
  }

  handleNavigateToLineItem(event) {
    const lineItemId = event.currentTarget.dataset.id;
    this[NavigationMixin.Navigate]({
      type: "standard__recordPage",
      attributes: {
        recordId: lineItemId,
        actionName: "view",
      },
    });
  }
}
