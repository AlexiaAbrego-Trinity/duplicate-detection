/**
 * @description Trigger for Bill Line Item duplicate detection
 * @author Trinity Development Team
 * @date 2025-08-30
 * @version 2.1.0
 *
 * This trigger follows Trinity design principles:
 * - Minimal logic in trigger, delegation to handler class
 * - Support for insert, update, and delete operations
 * - Clean separation between trigger events and business logic
 *
 * CHANGELOG:
 * v2.1.0 - Added before delete support for cleaning up Referenced_By__c references
 */
trigger BillLineItemDuplicateDetection on Bill_Line_Item__c (after insert, after update, before delete) {

    if (Trigger.isAfter) {
        if (Trigger.isInsert) {
            // Handle new records that need duplicate detection
            TRM_DuplicateDetectionHandler.handleAfterInsert(Trigger.new);
        }

        if (Trigger.isUpdate) {
            // Handle updated records that may need re-evaluation
            TRM_DuplicateDetectionHandler.handleAfterUpdate(Trigger.new, Trigger.oldMap);
        }
    }

    if (Trigger.isBefore && Trigger.isDelete) {
        // ✨ NEW: Clean up Referenced_By__c references when Line Items are deleted
        // IMPORTANT: Trigger.old does NOT include relationship fields like Bill__r.Patient_Id__c
        // We need to query explicitly to get Patient IDs for optimized cleanup

        Map<Id, Bill_Line_Item__c> recordsWithPatient = new Map<Id, Bill_Line_Item__c>([
            SELECT Id, Bill__c, Bill__r.Patient_Id__c
            FROM Bill_Line_Item__c
            WHERE Id IN :Trigger.old
        ]);

        TRM_DuplicateDetectionHandler.handleBeforeDelete(Trigger.old, recordsWithPatient);
    }
}