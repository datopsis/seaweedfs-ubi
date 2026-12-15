#!/usr/bin/env bash
#
# Role dispatcher and startup guards for seaweedfs-ubi.
#
# Three jobs, in order:
#   1. refuse a role this image does not support;
#   2. refuse a configuration that would be silently unsafe;
#   3. exec the server, so it runs as PID 1 and receives signals directly.
#
# There is no privileged phase. This script runs as the same non-root identity
# the server does, changes no ownership, and switches no user.
#
# Every variable this packaging adds uses the SEAWEEDFS_UBI_ prefix, so it can
# never collide with upstream's WEED_ configuration namespace.

set -euo pipefail

WEED=/usr/local/bin/weed

# EX_CONFIG from sysexits: the configuration is wrong, not the software.
EX_CONFIG=78

refuse() {
	printf 'seaweedfs-ubi: %s\n' "$1" >&2
	shift
	while [ "$#" -gt 0 ]; do
		printf 'seaweedfs-ubi:   %s\n' "$1" >&2
		shift
	done
	exit "$EX_CONFIG"
}

# A boolean this image defines is either true or false. A misspelling is a
# configuration error, never a silent fallback to the unsafe side.
boolean() {
	local name="$1" value="$2" default="$3"
	[ -n "$value" ] || value="$default"
	case "$value" in
	true | TRUE | True) return 0 ;;
	false | FALSE | False) return 1 ;;
	*)
		refuse "${name} is set to '${value}', which is not true or false." \
			"A misspelled toggle must not quietly disable a control, so this is refused." \
			"Set it to true or false, or unset it to use the default (${default})."
		;;
	esac
}

# Whether the operator already passed a flag, so an injected default never
# overrides an explicit choice.
has_flag() {
	local want="$1"
	shift
	local argument
	for argument in "$@"; do
		case "$argument" in
		"$want" | "$want"=*) return 0 ;;
		esac
	done
	return 1
}

# The value of -name=value or -name value, empty when absent.
flag_value() {
	local want="$1"
	shift
	local previous=""
	local argument
	for argument in "$@"; do
		case "$argument" in
		"$want"=*)
			printf '%s' "${argument#*=}"
			return 0
			;;
		esac
		if [ "$previous" = "$want" ]; then
			printf '%s' "$argument"
			return 0
		fi
		previous="$argument"
	done
	return 0
}

# The filer subcommand can also launch other servers. Those bypass the guards
# on their standalone roles (notably S3's identity check), and SFTP, WebDAV,
# and IAM are outside this image's qualified separated-role profile. Inspect
# every occurrence: a later true must not override an earlier false unnoticed.
refuse_filer_embedded_services() {
	local argument flag
	for argument in "$@"; do
		for flag in -s3 --s3 -webdav --webdav -iam --iam -sftp --sftp; do
			case "$argument" in
			"$flag")
				refuse "the filer role cannot start the embedded ${flag##*-} service." \
					"Run supported roles in separate containers; unsupported services" \
					"are outside this image's qualified boundary."
				;;
			"$flag"=*)
				case "${argument#*=}" in
				false | 0) ;;
				*)
					refuse "the filer role cannot start the embedded ${flag##*-} service." \
						"Run supported roles in separate containers; unsupported services" \
						"are outside this image's qualified boundary."
					;;
				esac
				;;
			esac
		done
	done
}

# A later duplicate true flag must not re-enable a service after an earlier
# false. Accept only explicit false, in either Go flag spelling.
refuse_mini_unsupported_services() {
	local previous="" argument flag
	for argument in "$@"; do
		if [ -n "$previous" ]; then
			[ "$argument" = false ] ||
				refuse "mini cannot enable ${previous}: that service is outside this image's supported boundary."
			previous=""
			continue
		fi
		for flag in -webdav --webdav -admin.ui --admin.ui -mq.broker --mq.broker; do
			case "$argument" in
			"$flag") previous="$flag" ;;
			"$flag"=*)
				[ "${argument#*=}" = false ] ||
					refuse "mini cannot enable ${flag}: that service is outside this image's supported boundary."
				;;
			esac
		done
	done
	[ -z "$previous" ] || refuse "mini requires an explicit false value for ${previous}."
}

# Upstream defaults the master metadata directory and the volume data directory
# to the process temporary directory. On this image that is a tmpfs, so a
# forgotten flag produces a component that reports healthy and loses its state
# on restart. That is worse than a failure, so it is made into one.
require_data_directory() {
	local role="$1" flag="$2"
	shift 2
	local value
	value="$(flag_value "$flag" "$@")"

	if [ -z "$value" ]; then
		refuse "the ${role} role was started without ${flag}." \
			"Upstream would default it to the temporary directory, which on this image" \
			"is a tmpfs: the ${role} would start, report healthy, and lose its state on" \
			"restart. Pass ${flag}=/data/${role} and mount a volume there." \
			"To accept upstream's behaviour instead, set SEAWEEDFS_UBI_REQUIRE_EXPLICIT_DATA_DIR=false."
	fi

	case "$value" in
	/tmp | /tmp/* | /var/tmp | /var/tmp/* | . | ./*)
		refuse "the ${role} role was given ${flag}=${value}, which is a temporary path." \
			"Durable state stored there does not survive a restart." \
			"To accept that, set SEAWEEDFS_UBI_REQUIRE_EXPLICIT_DATA_DIR=false."
		;;
	esac
}

# With no configuration file and no identities, upstream treats every S3 request
# as an allow-all anonymous caller -- including writes. A configuration file
# that loads zero identities denies everything instead, so an empty secret mount
# already fails closed and only the missing one needs a guard.
require_s3_identities() {
	local role="$1" config_flag="$2"
	shift 2

	local config
	config="$(flag_value "$config_flag" "$@")"
	if [ -n "$config" ]; then
		if [ ! -f "$config" ]; then
			refuse "${config_flag}=${config} does not exist." \
				"Refusing rather than starting, because upstream would fall back to" \
				"allow-all anonymous access."
		fi
		return 0
	fi

	if has_flag -iam.config "$@" || has_flag -s3.iam.config "$@"; then
		return 0
	fi

	if [ -n "${AWS_ACCESS_KEY_ID:-}" ] && [ -n "${AWS_SECRET_ACCESS_KEY:-}" ]; then
		return 0
	fi

	refuse "the ${role} role was started with no S3 identity source." \
		"Upstream would serve every request as an allow-all anonymous caller, which" \
		"permits writes and deletes, not just reads." \
		"Provide ${config_flag}=/path/to/s3.json, or set AWS_ACCESS_KEY_ID and" \
		"AWS_SECRET_ACCESS_KEY." \
		"If identities are held in the filer, this guard cannot see them; set" \
		"SEAWEEDFS_UBI_REQUIRE_S3_AUTH=false and rely on your own review."
}

# Supplying a certificate without port.https upgrades the main S3 listener to
# TLS. Supplying both does not move TLS to the second port: upstream leaves the
# original listener serving plaintext beside it. That is useful during a
# deliberate migration, but it is an unsafe surprise for an operator who reads
# port.https as "make this port HTTPS", so the combination fails closed unless
# the plaintext listener is explicitly accepted.
require_no_plaintext_beside_tls() {
	local role="$1" prefix="$2"
	shift 2

	local cert_flag="-${prefix}cert.file" https_flag="-${prefix}port.https" https_port
	has_flag "$cert_flag" "$@" || return 0
	has_flag "$https_flag" "$@" || return 0

	https_port="$(flag_value "$https_flag" "$@")"
	[ "$https_port" = "0" ] && return 0

	refuse "the ${role} role was given ${cert_flag} together with ${https_flag}." \
		"Upstream starts TLS on ${https_flag} and leaves the original S3 port" \
		"serving plaintext. Omit ${https_flag} to upgrade the main listener to TLS." \
		"For a deliberate dual-listener migration, set" \
		"SEAWEEDFS_UBI_ALLOW_PLAINTEXT_BESIDE_TLS=true."
}

# Whether a Go boolean flag ends up enabled. Go keeps the last occurrence, so
# every occurrence is read, in order, in both single- and double-dash spelling.
flag_enabled() {
	local want="$1"
	shift
	local enabled=false argument
	for argument in "$@"; do
		case "$argument" in
		"-${want}" | "--${want}") enabled=true ;;
		"-${want}"=* | "--${want}"=*)
			case "${argument#*=}" in
			false | False | FALSE | f | F | 0) enabled=false ;;
			*) enabled=true ;;
			esac
			;;
		esac
	done
	[ "$enabled" = true ]
}

# STS runs on the S3 listener. It returns temporary secret keys and accepts
# session tokens, and the IAM API beside it manages identities. Over plaintext
# all of that crosses the network in the clear, so a configuration that turns
# either on must also give the listener a certificate and key, unless TLS is
# terminated in front of the gateway and the operator says so.
require_tls_for_sts() {
	local role="$1" prefix="$2"
	shift 2

	local config_flag="-${prefix}iam.config" api_flag="${prefix}iam"
	has_flag "$config_flag" "$@" || flag_enabled "$api_flag" "$@" || return 0
	has_flag "-${prefix}cert.file" "$@" && has_flag "-${prefix}key.file" "$@" && return 0

	refuse "the ${role} role was given ${config_flag} or -${api_flag} without TLS on its S3 listener." \
		"That listener then serves STS, which returns temporary secret keys and accepts" \
		"session tokens, in plaintext. Give it -${prefix}cert.file and -${prefix}key.file" \
		"(see docs/STS.md). If a trusted proxy terminates TLS in front of the gateway," \
		"set SEAWEEDFS_UBI_ALLOW_PLAINTEXT_STS=true."
}

# Upstream enables its IAM management API by default, and with it starts
# advanced IAM and STS whenever any signing key is available -- including a
# jwt.filer_signing.key in security.toml or an SSE-S3 key on the filer. That
# would put STS on the listener without the operator having asked for it, so it
# is off unless asked for; an explicit -iam is honoured.
#
# When the operator does configure STS with -iam.config, the IAM route must stay
# on: in 4.53 it is the handler that verifies an AWS-SDK-shaped AssumeRole (form
# body, no x-amz-content-sha256 header) before the body is parsed. Without it the
# fallback STS handler parses the body first and every such request fails its
# signature check. The route's management API is pinned read-only.
configure_iam_route() {
	local prefix="$1"
	shift
	if has_flag "-${prefix}iam.config" "$@"; then
		has_flag "-${prefix}iam.readOnly" "$@" || has_flag "--${prefix}iam.readOnly" "$@" ||
			injected+=("-${prefix}iam.readOnly=true")
		return 0
	fi
	has_flag "-${prefix}iam" "$@" || has_flag "--${prefix}iam" "$@" ||
		injected+=("-${prefix}iam=false")
}

# Two upstream S3 defaults diverge from the S3 API in ways a client will not
# expect, and one of them loses data.
#
#   allowDeleteBucketNotEmpty=true  DeleteBucket on a bucket that still holds
#                                   objects deletes all of them. The S3 API
#                                   answers BucketNotEmpty instead, so a client
#                                   written against S3 gets silent bulk deletion
#                                   where it expected an error.
#   autoCreateBucket=true           A PUT into a bucket that does not exist
#                                   creates it, for admin identities. The S3 API
#                                   answers NoSuchBucket, so a typo becomes a new
#                                   bucket rather than a failure.
#
# Both are turned off, for the standalone profile as well as the S3 role: a
# fixture that is more permissive than the thing it stands in for lets tests pass
# against behaviour production will not have. An operator who wants upstream's
# behaviour passes the flag explicitly, which is honoured.
apply_s3_bucket_defaults() {
	local prefix="$1"
	shift
	has_flag "-${prefix}allowDeleteBucketNotEmpty" "$@" ||
		injected+=("-${prefix}allowDeleteBucketNotEmpty=false")
	has_flag "-${prefix}autoCreateBucket" "$@" ||
		injected+=("-${prefix}autoCreateBucket=false")
}

usage() {
	cat >&2 <<-'USAGE'
		seaweedfs-ubi: no role given.

		Supported roles, each in its own container:
		  master   coordination and volume assignment   9333 / 19333
		  volume   object storage                       8080 / 18080
		  filer    file and bucket metadata             8888 / 18888
		  s3       the S3 API                           8333

		Informational:
		  version, shell

		Local development only, and never a production posture:
		  mini     every role in one process, requires SEAWEEDFS_UBI_STANDALONE=true

		Example:
		  master -mdir=/data -ip=seaweedfs-master
	USAGE
	exit "$EX_CONFIG"
}

main() {
	[ "$#" -gt 0 ] || usage

	local role="$1"
	shift

	local guard_dirs=true guard_auth=true allow_plaintext_beside_tls=false
	local allow_plaintext_sts=false
	local log_format="${SEAWEEDFS_UBI_LOG_FORMAT:-json}"
	local global_flags=(-logtostderr=true)
	case "$log_format" in
	json) global_flags+=(-log_json=true) ;;
	text) ;;
	*)
		refuse "SEAWEEDFS_UBI_LOG_FORMAT is set to '${log_format}', which is not supported." \
			"Set it to json or text. The default is json."
		;;
	esac
	boolean SEAWEEDFS_UBI_REQUIRE_EXPLICIT_DATA_DIR \
		"${SEAWEEDFS_UBI_REQUIRE_EXPLICIT_DATA_DIR:-}" true || guard_dirs=false
	boolean SEAWEEDFS_UBI_REQUIRE_S3_AUTH \
		"${SEAWEEDFS_UBI_REQUIRE_S3_AUTH:-}" true || guard_auth=false
	if boolean SEAWEEDFS_UBI_ALLOW_PLAINTEXT_BESIDE_TLS \
		"${SEAWEEDFS_UBI_ALLOW_PLAINTEXT_BESIDE_TLS:-}" false; then
		allow_plaintext_beside_tls=true
	fi
	if boolean SEAWEEDFS_UBI_ALLOW_PLAINTEXT_STS \
		"${SEAWEEDFS_UBI_ALLOW_PLAINTEXT_STS:-}" false; then
		allow_plaintext_sts=true
	fi

	local injected=()

	case "$role" in
	master)
		[ "$guard_dirs" = true ] && require_data_directory master -mdir "$@"
		;;
	volume)
		[ "$guard_dirs" = true ] && require_data_directory volume -dir "$@"
		;;
	filer)
		# The filer's store location comes from filer.toml rather than a flag, so
		# its durability is the operator's. Do not allow its opt-in embedded
		# services to bypass the separated-role boundary or S3 startup guards.
		refuse_filer_embedded_services "$@"
		;;
	s3)
		[ "$guard_auth" = true ] && require_s3_identities s3 -config "$@"
		[ "$allow_plaintext_beside_tls" = true ] ||
			require_no_plaintext_beside_tls s3 "" "$@"
		[ "$allow_plaintext_sts" = true ] || require_tls_for_sts s3 "" "$@"
		configure_iam_route "" "$@"

		# In 4.53 the S3 role also opens an Iceberg REST Catalog on 8181 and a
		# Lance Namespace server on 9101 unless each is given 0. Neither is in
		# this image's boundary, and lakekeeper-ubi is this organization's
		# qualified Iceberg catalog, so a second unqualified one must not appear
		# on a default port.
		if ! boolean SEAWEEDFS_UBI_ENABLE_ICEBERG_CATALOG \
			"${SEAWEEDFS_UBI_ENABLE_ICEBERG_CATALOG:-}" false; then
			has_flag -port.iceberg "$@" || injected+=(-port.iceberg=0)
		fi
		if ! boolean SEAWEEDFS_UBI_ENABLE_LANCE_NAMESPACE \
			"${SEAWEEDFS_UBI_ENABLE_LANCE_NAMESPACE:-}" false; then
			has_flag -port.lance "$@" || injected+=(-port.lance=0)
		fi

		apply_s3_bucket_defaults "" "$@"
		;;
	mini)
		if ! boolean SEAWEEDFS_UBI_STANDALONE "${SEAWEEDFS_UBI_STANDALONE:-}" false; then
			refuse "the standalone role 'mini' is not enabled." \
				"It runs every component in one process, which is useful locally and is" \
				"never a supported production posture: inter-component mTLS and volume" \
				"JWTs protect a network that does not exist inside one process, there is" \
				"no replication, and nothing separates the S3 API from stored bytes." \
				"To use it for local work or a test fixture, set SEAWEEDFS_UBI_STANDALONE=true."
		fi

		printf 'seaweedfs-ubi: starting the standalone profile.\n' >&2
		printf 'seaweedfs-ubi:   Not supported for production. In one process there is no\n' >&2
		printf 'seaweedfs-ubi:   inter-component authentication, no replication, and no\n' >&2
		printf 'seaweedfs-ubi:   isolation between the S3 API and stored data.\n' >&2

		[ "$guard_dirs" = true ] && require_data_directory mini -dir "$@"
		[ "$guard_auth" = true ] && require_s3_identities mini -s3.config "$@"
		[ "$allow_plaintext_beside_tls" = true ] ||
			require_no_plaintext_beside_tls mini "s3." "$@"
		[ "$allow_plaintext_sts" = true ] || require_tls_for_sts mini "s3." "$@"
		configure_iam_route "s3." "$@"

		# mini enables more than the object store by default. WebDAV, the MQ
		# broker and the Admin UI are outside the standalone boundary. Explicit
		# true flags cannot override that boundary. Disabling the UI removes
		# its management routes, but mini still opens admin health/metrics HTTP
		# and worker gRPC listeners, which must stay network-isolated.
		refuse_mini_unsupported_services "$@"
		has_flag -webdav "$@" || injected+=(-webdav=false)
		has_flag -admin.ui "$@" || injected+=(-admin.ui=false)
		has_flag -mq.broker "$@" || injected+=(-mq.broker=false)

		# 4.53 otherwise adds 12535/22535 alongside the legacy admin ports.
		# Keep the established standalone inventory and disable the extra pair.
		has_flag -admin.port "$@" || injected+=(-admin.port=23646)
		has_flag -admin.port.legacy "$@" || injected+=(-admin.port.legacy=0)

		# mini opens the Iceberg catalog and Lance namespace too, under its own
		# s3-prefixed flag names rather than the s3 role's. They were left running
		# here once, which is why tests/smoke.sh now asserts the listener set from
		# a running container instead of trusting this code to be complete.
		if ! boolean SEAWEEDFS_UBI_ENABLE_ICEBERG_CATALOG \
			"${SEAWEEDFS_UBI_ENABLE_ICEBERG_CATALOG:-}" false; then
			has_flag -s3.port.iceberg "$@" || injected+=(-s3.port.iceberg=0)
		fi
		if ! boolean SEAWEEDFS_UBI_ENABLE_LANCE_NAMESPACE \
			"${SEAWEEDFS_UBI_ENABLE_LANCE_NAMESPACE:-}" false; then
			has_flag -s3.port.lance "$@" || injected+=(-s3.port.lance=0)
		fi

		apply_s3_bucket_defaults "s3." "$@"
		;;
	version)
		exec "$WEED" version
		;;
	shell)
		exec "$WEED" shell "$@"
		;;
	-h | --help | help)
		usage
		;;
	*)
		refuse "'${role}' is not a role this image supports." \
			"Supported: master, volume, filer, s3, the informational version, and the administrative shell." \
			"The standalone role mini requires SEAWEEDFS_UBI_STANDALONE=true." \
			"Everything else, including server, webdav, iam, mount and the message" \
			"broker, is outside this image's qualified boundary and is refused rather" \
			"than started untested."
		;;
	esac

	# exec, so the server is PID 1 and receives signals directly. Logs go to the
	# container's streams; no writable log path is required.
	exec "$WEED" "${global_flags[@]}" "$role" ${injected[@]+"${injected[@]}"} "$@"
}

main "$@"
