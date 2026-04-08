import { LightningElement, api, wire } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import getLineItemDuplicateAlert from "@salesforce/apex/TRM_DuplicateDetectionApi.getLineItemDuplicateAlert";

export default class TrmLineItemDuplicateAlert extends NavigationMixin(
  LightningElement,
) {
  @api recordId;

  alertData;
  error;
  isLoading = true;
  showMatches = false;

  @wire(getLineItemDuplicateAlert, { lineItemId: "$recordId" })
  wiredAlertData({ error, data }) {
    this.isLoading = false;
    if (data) {
      this.alertData = data;
      this.error = undefined;
    } else if (error) {
      this.error = error;
      this.alertData = undefined;
      console.error("Error loading line item duplicate alert:", error);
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
    return "This line item has been detected as a potential duplicate.";
  }

  get referencedByCountLabel() {
    const count = this.alertData.referencedByCount || 0;
    return `${count} Reference${count > 1 ? "s" : ""}`;
  }

  get referencingCasesCountLabel() {
    const count = this.alertData.referencingCasesCount || 0;
    return `${count} Newer Case${count > 1 ? "s" : ""}`;
  }

  get hasReferences() {
    return (
      this.alertData &&
      this.alertData.references &&
      this.alertData.references.length > 0
    );
  }

  get references() {
    if (!this.alertData || !this.alertData.references) {
      return [];
    }

    // Process references to add field indicators
    return this.alertData.references.map((ref) => {
      const matchingFields = ref.matchingFields || [];
      return {
        ...ref,
        hasPatient: matchingFields.includes("patient"),
        hasProcedure: matchingFields.includes("procedure"),
        hasCharge: matchingFields.includes("charge"),
        hasServiceStartDate: matchingFields.includes("serviceStartDate"),
        hasServiceEndDate: matchingFields.includes("serviceEndDate"),
        isExact: ref.matchType === "Exact",
        isPotential: ref.matchType === "Potential",
        matchClass:
          ref.matchType === "Exact"
            ? "reference-card reference-exact"
            : "reference-card reference-potential",
        patientClass: matchingFields.includes("patient")
          ? "field-icon field-match"
          : "field-icon field-no-match",
        procedureClass: matchingFields.includes("procedure")
          ? "field-icon field-match"
          : "field-icon field-no-match",
        chargeClass: matchingFields.includes("charge")
          ? "field-icon field-match"
          : "field-icon field-no-match",
        serviceStartClass: matchingFields.includes("serviceStartDate")
          ? "field-icon field-match"
          : "field-icon field-no-match",
        serviceEndClass: matchingFields.includes("serviceEndDate")
          ? "field-icon field-match"
          : "field-icon field-no-match",
      };
    });
  }

  get toggleButtonLabel() {
    return this.showMatches ? "Hide Details" : "Show Details";
  }

  get toggleButtonIcon() {
    return this.showMatches ? "utility:chevronup" : "utility:chevrondown";
  }

  handleToggleMatches() {
    this.showMatches = !this.showMatches;
  }

  handleNavigateToReference(event) {
    const caseId = event.currentTarget.dataset.caseid;
    if (caseId) {
      this[NavigationMixin.Navigate]({
        type: "standard__recordPage",
        attributes: {
          recordId: caseId,
          objectApiName: "Case",
          actionName: "view",
        },
      });
    }
  }
}
