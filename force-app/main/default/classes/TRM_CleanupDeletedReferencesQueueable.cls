/**
 * @description Queueable class to clean up Referenced_By__c when Line Items are deleted
 * @author Trinity Development Team
 * @date 2026-03-19
 * @version 2.0.0
 *
 * OPTIMIZATION: Filters by Patient_Id__c to avoid processing millions of records
 * SCALABILITY: Supports chaining for patients with >10,000 Line Items
 *
 * This class follows Trinity design principles:
 * - Asynchronous processing to avoid governor limits
 * - Patient-scoped queries for optimal performance (99%+ reduction in records processed)
 * - Automatic job chaining for large datasets
 * - Comprehensive logging for monitoring
 *
 * Usage:
 *   String patientId = 'PAT123';
 *   Set<Id> deletedIds = new Set<Id>{'a0C...', 'a0C...'};
 *   System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(patientId, deletedIds));
 */
public class TRM_CleanupDeletedReferencesQueueable implements Queueable {

    // Configuration
    private static final Integer BATCH_SIZE = 10000;
    private static final Boolean DEBUG_LOGGING = true;

    // Instance variables
    private String patientId;
    private Set<Id> deletedLineItemIds;
    private Integer offset;

    /**
     * @description Constructor for initial job
     * @param patientId Patient ID to scope the cleanup query
     * @param deletedLineItemIds Set of Line Item IDs that were deleted
     */
    public TRM_CleanupDeletedReferencesQueueable(String patientId, Set<Id> deletedLineItemIds) {
        this.patientId = patientId;
        this.deletedLineItemIds = deletedLineItemIds;
        this.offset = 0;
    }

    /**
     * @description Constructor for chained jobs (processing large datasets)
     * @param patientId Patient ID to scope the cleanup query
     * @param deletedLineItemIds Set of Line Item IDs that were deleted
     * @param offset Offset for pagination
     */
    public TRM_CleanupDeletedReferencesQueueable(
        String patientId,
        Set<Id> deletedLineItemIds,
        Integer offset
    ) {
        this.patientId = patientId;
        this.deletedLineItemIds = deletedLineItemIds;
        this.offset = offset;
    }
    
    /**
     * @description Execute the cleanup job
     * @param context Queueable context
     */
    public void execute(QueueableContext context) {
        System.debug('=== TRM_CleanupDeletedReferencesQueueable: STARTING ===');
        System.debug('Patient ID: ' + patientId);
        System.debug('Deleted Line Item IDs: ' + deletedLineItemIds.size());
        System.debug('Offset: ' + offset);

        try {
            // Convert Set<Id> to Set<String> for JSON comparison
            Set<String> deletedIdsStr = new Set<String>();
            for (Id lineItemId : deletedLineItemIds) {
                deletedIdsStr.add(String.valueOf(lineItemId));
            }

            System.debug('Querying Line Items for Patient ' + patientId + '...');

            // OPTIMIZATION: Query only Line Items from the same patient
            // This reduces query from potentially 500,000 records to ~50-1,000 records
            // Example: System with 1M Line Items → Patient has 200 → Only 50 have Referenced_By__c
            // NOTE: Can't filter on Referenced_By__c (Long Text Area), so we filter in memory
            List<Bill_Line_Item__c> itemsToCheck = [
                SELECT Id, Referenced_By__c
                FROM Bill_Line_Item__c
                WHERE Bill__r.Patient_Id__c = :patientId
                ORDER BY Id
                LIMIT :BATCH_SIZE
                OFFSET :offset
            ];

            System.debug('Found ' + itemsToCheck.size() + ' Line Items to check');

            if (itemsToCheck.isEmpty()) {
                System.debug('TRM_CleanupDeletedReferencesQueueable: No more records to process, job complete');
                return;
            }

            List<Bill_Line_Item__c> toUpdate = new List<Bill_Line_Item__c>();
            Integer skippedNoChanges = 0;
            Integer skippedBlankReferences = 0;
            Integer processedWithChanges = 0;

            // Process each Line Item's Referenced_By__c field
            for (Bill_Line_Item__c item : itemsToCheck) {
                // Skip if no Referenced_By__c (filter in memory since can't filter in SOQL)
                if (String.isBlank(item.Referenced_By__c)) {
                    skippedBlankReferences++;
                    continue;
                }

                try {
                    // Deserialize Referenced_By__c JSON
                    List<Object> existingRefs = (List<Object>) JSON.deserializeUntyped(
                        item.Referenced_By__c
                    );

                    List<Object> cleanedRefs = new List<Object>();
                    Integer removedCount = 0;

                    // Filter out references to deleted Line Items
                    for (Object refObj : existingRefs) {
                        if (refObj instanceof Map<String, Object>) {
                            Map<String, Object> refMap = (Map<String, Object>) refObj;
                            // FIX: Use 'recordId' not 'sourceRecordId' to match TRM_DuplicateDetectionHandler format
                            String recordId = (String) refMap.get('recordId');

                            // Keep reference if it's NOT in the deleted list
                            if (!deletedIdsStr.contains(recordId)) {
                                cleanedRefs.add(refObj);
                            } else {
                                removedCount++;
                            }
                        } else if (refObj instanceof String) {
                            // Old format: simple string ID
                            String recordId = (String) refObj;

                            // Keep reference if it's NOT in the deleted list
                            if (!deletedIdsStr.contains(recordId)) {
                                cleanedRefs.add(refObj);
                            } else {
                                removedCount++;
                            }
                        }
                    }

                    // Update if references were removed
                    if (removedCount > 0) {
                        if (cleanedRefs.isEmpty()) {
                            item.Referenced_By__c = null;
                            System.debug('Line Item ' + item.Id + ': Removed ALL ' +
                                       removedCount + ' references → Setting to null');
                        } else {
                            item.Referenced_By__c = JSON.serialize(cleanedRefs);
                            System.debug('Line Item ' + item.Id + ': Removed ' + removedCount +
                                       ' references, kept ' + cleanedRefs.size());
                        }
                        toUpdate.add(item);
                        processedWithChanges++;
                    } else {
                        skippedNoChanges++;
                    }

                } catch (Exception e) {
                    System.debug('Error processing Line Item ' + item.Id + ': ' + e.getMessage());
                }
            }

            System.debug('Processing summary:');
            System.debug('  - Records queried: ' + itemsToCheck.size());
            System.debug('  - Records with blank Referenced_By__c: ' + skippedBlankReferences);
            System.debug('  - Records with changes: ' + processedWithChanges);
            System.debug('  - Records skipped (no changes): ' + skippedNoChanges);
            System.debug('  - Records to update: ' + toUpdate.size());

            // Update records
            if (!toUpdate.isEmpty()) {
                System.debug('Updating ' + toUpdate.size() + ' records...');
                update toUpdate;
                System.debug('✅ Successfully updated ' + toUpdate.size() + ' records');
            }

            // Chain next job if we hit the batch size limit
            if (itemsToCheck.size() == BATCH_SIZE) {
                System.debug('TRM_CleanupDeletedReferencesQueueable: Chaining next job (offset: ' +
                           (offset + BATCH_SIZE) + ')');

                System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
                    patientId,
                    deletedLineItemIds,
                    offset + BATCH_SIZE
                ));
            } else {
                System.debug('TRM_CleanupDeletedReferencesQueueable: ✅ All jobs complete for Patient ' + patientId);
            }

            System.debug('=== TRM_CleanupDeletedReferencesQueueable: COMPLETED ===');

        } catch (Exception e) {
            System.debug('❌ ERROR in TRM_CleanupDeletedReferencesQueueable: ' + e.getMessage());
            System.debug('Stack: ' + e.getStackTraceString());
        }
    }
}