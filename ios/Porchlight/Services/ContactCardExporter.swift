import Foundation

enum ContactCardExporter {
    static func vcf(phoneNumber: String) -> String {
        """
        BEGIN:VCARD
        VERSION:3.0
        N:Porchlight;Wake-Up;;;
        FN:Porchlight Wake-Up
        ORG:Porchlight
        TEL;TYPE=CELL,VOICE:\(phoneNumber)
        NOTE:Porchlight overnight wake-up calls. Turn on Emergency Bypass for Ringtone so this contact can ring through Silent Mode and Sleep Focus.
        END:VCARD
        """
    }

    static func writeTemporaryCard(phoneNumber: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Porchlight-Wake-Up.vcf")
        try vcf(phoneNumber: phoneNumber).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
