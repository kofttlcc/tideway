module github.com/sagernet/sing-openvpn

go 1.24.0

require (
	github.com/RyuaNerin/go-krypto v1.3.0
	github.com/anchore/go-lzo v0.1.0
	github.com/dgryski/go-camellia v0.0.0-20191119043421-69a8a13fb23d
	github.com/google/certificate-transparency-go v1.3.2
	github.com/pierrec/lz4/v4 v4.1.21
	github.com/sagernet/sing v0.8.12-0.20260702081104-2ded2af32d3d
	github.com/tjfoc/gmsm v1.4.1
	golang.org/x/crypto v0.48.0
)

require golang.org/x/sys v0.41.0 // indirect

replace (
	github.com/RyuaNerin/go-krypto => ../../Vendor/go-modules/github.com/!ryua!nerin/go-krypto@v1.3.0
	github.com/anchore/go-lzo => ../../Vendor/go-modules/github.com/anchore/go-lzo@v0.1.0
	github.com/dgryski/go-camellia => ../../Vendor/go-modules/github.com-dgryski-go-camellia@v0.0.0-20191119043421-69a8a13fb23d
	github.com/google/certificate-transparency-go => ../../Vendor/go-modules/github.com/google/certificate-transparency-go@v1.3.2
	github.com/pierrec/lz4/v4 => ../../Vendor/go-modules/github.com/pierrec/lz4/v4@v4.1.26
	github.com/sagernet/sing => ../sing
	github.com/tjfoc/gmsm => ../../Vendor/go-modules/github.com/tjfoc/gmsm@v1.4.1
	golang.org/x/crypto => ../../Vendor/go-modules/golang.org/x/crypto@v0.54.0
	golang.org/x/sys => ../../Vendor/go-modules/golang.org/x/sys@v0.47.0
	golang.org/x/term => ../../Vendor/go-modules/golang.org/x/term@v0.45.0
	golang.org/x/text => ../../Vendor/go-modules/golang.org/x/text@v0.40.0
)
