package io.github.am28z.phonebridge.bridge.data

import android.content.Context
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.ContactsContract.CommonDataKinds.Photo

/** Reads contacts that have at least one phone number. Requires READ_CONTACTS. */
class ContactsRepository(private val context: Context) {
  data class PhoneRow(val number: String, val label: String)
  data class ContactRow(val id: Long, val displayName: String, val phones: List<PhoneRow>, val photoJpeg: ByteArray?)

  fun query(includePhotos: Boolean = true): List<ContactRow> {
    val byId = LinkedHashMap<Long, Pair<String, MutableList<PhoneRow>>>()
    context.contentResolver.query(
      Phone.CONTENT_URI,
      arrayOf(Phone.CONTACT_ID, Phone.DISPLAY_NAME_PRIMARY, Phone.NUMBER, Phone.NORMALIZED_NUMBER, Phone.TYPE, Phone.LABEL),
      null,
      null,
      "${Phone.DISPLAY_NAME_PRIMARY} ASC",
    )?.use { c ->
      while (c.moveToNext()) {
        val id = c.getLong(0)
        val name = c.getString(1).orEmpty()
        val number = c.getString(3) ?: c.getString(2) ?: continue
        val label = Phone.getTypeLabel(context.resources, c.getInt(4), c.getString(5)).toString()
        val entry = byId.getOrPut(id) { name to mutableListOf() }
        if (entry.second.none { it.number == number }) entry.second += PhoneRow(number, label)
      }
    }
    val photos = if (includePhotos) thumbnails() else emptyMap()
    return byId.map { (id, value) -> ContactRow(id, value.first, value.second, photos[id]) }
  }

  /**
   * Thumbnails for every contact that has one, in a single query. Looking photos up one
   * contact at a time took minutes on a phone with 17,000 contacts.
   */
  private fun thumbnails(): Map<Long, ByteArray> {
    val out = HashMap<Long, ByteArray>()
    runCatching {
      context.contentResolver.query(
        ContactsContract.Data.CONTENT_URI,
        arrayOf(ContactsContract.Data.CONTACT_ID, Photo.PHOTO),
        "${ContactsContract.Data.MIMETYPE} = ? AND ${Photo.PHOTO} IS NOT NULL",
        arrayOf(Photo.CONTENT_ITEM_TYPE),
        null,
      )?.use { c ->
        while (c.moveToNext()) {
          val id = c.getLong(0)
          if (out.containsKey(id)) continue
          val blob = c.getBlob(1) ?: continue
          if (blob.size <= MAX_PHOTO_BYTES) out[id] = blob
        }
      }
    }
    return out
  }

  companion object {
    const val MAX_PHOTO_BYTES = 48 * 1024
  }
}
